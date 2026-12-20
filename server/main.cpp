#include "match.hpp"

#include <arpa/inet.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cerrno>
#include <charconv>
#include <chrono>
#include <csignal>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <thread>

namespace rf {
namespace {
volatile std::sig_atomic_t stopped=0;
void stop(int) { stopped=1; }

int number(std::string_view value,int low,int high) {
    int result{};
    const auto parsed=std::from_chars(value.data(),value.data()+value.size(),result);
    if (parsed.ec!=std::errc{} || parsed.ptr!=value.data()+value.size() || result<low || result>high)
        throw std::runtime_error("value outside supported range");
    return result;
}

bool identifier(std::string_view value) {
    return !value.empty() && value.size()<=24 &&
           value.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")==std::string_view::npos;
}

struct Options {
    std::filesystem::path content{"client/content"}, replay;
    std::string map{"switchyard"}, bind{"127.0.0.1"}, code{"relay"}, action;
    Rules rules;
    int port{28711}, bots{3}, exitTicks{};
    bool rotate{};
};

Options options(int argc,char** argv) {
    Options opts;
    for (int i=1;i<argc;++i) {
        const std::string_view key=argv[i];
        if (key=="--validate" || key=="--self-test" || key=="--help") {
            if (!opts.action.empty()) throw std::runtime_error("choose one action");
            opts.action=key;
            continue;
        }
        if (key=="--chase-only") {
            opts.rules.chaseOnly=true;
            continue;
        }
        if (key=="--rotate") {
            opts.rotate=true;
            continue;
        }
        const bool takesValue=key=="--content" || key=="--record" || key=="--map" || key=="--bind" ||
            key=="--code" || key=="--port" || key=="--bots" || key=="--seconds" || key=="--target" ||
            key=="--skill" || key=="--seed" || key=="--exit-ticks" || key=="--mode";
        if (!takesValue) throw std::runtime_error("unknown option");
        if (i+1==argc) throw std::runtime_error("option value missing");
        const std::string_view value=argv[++i];
        if (key=="--content") opts.content=value;
        else if (key=="--record") opts.replay=value;
        else if (key=="--map") opts.map=value;
        else if (key=="--bind") opts.bind=value;
        else if (key=="--code") opts.code=value;
        else if (key=="--port") opts.port=number(value,0,65535);
        else if (key=="--bots") opts.bots=number(value,0,slots);
        else if (key=="--seconds") opts.rules.seconds=number(value,3,600);
        else if (key=="--target") opts.rules.target=number(value,1,200);
        else if (key=="--skill") opts.rules.skill=number(value,0,2);
        else if (key=="--seed") opts.rules.seed=number(value,1,2147483647);
        else if (key=="--exit-ticks") opts.exitTicks=number(value,1,108100);
        else if (key=="--mode") opts.rules.mode=parse_mode(value);
        else throw std::runtime_error("unknown option");
    }
    if (!identifier(opts.map) || !identifier(opts.code)) throw std::runtime_error("invalid map ID or lobby code");
    if (opts.rotate && !opts.replay.empty()) throw std::runtime_error("rotation and single-round recording are separate");
    if (opts.rules.mode==Mode::drill) opts.bots=0;
    return opts;
}

struct Datagram {
    std::string_view data;
    sockaddr_in endpoint{};
};

class Socket {
public:
    Socket(std::string_view bind,int port) {
        sockaddr_in address{};
        address.sin_family=AF_INET;
        address.sin_port=htons(port);
        const std::string host(bind);
        if (inet_pton(AF_INET,host.c_str(),&address.sin_addr)!=1) throw std::runtime_error("invalid IPv4 bind");
        fd=socket(AF_INET,SOCK_DGRAM,0);
        if (fd<0) throw std::runtime_error("cannot open socket");
        socklen_t size=sizeof(address);
        if (fcntl(fd,F_SETFL,O_NONBLOCK)<0 ||
            ::bind(fd,reinterpret_cast<sockaddr*>(&address),size)<0 ||
            getsockname(fd,reinterpret_cast<sockaddr*>(&address),&size)<0) {
            const auto reason=std::string(std::strerror(errno));
            close(fd);
            throw std::runtime_error("cannot bind UDP socket: "+reason);
        }
        boundPort=ntohs(address.sin_port);
    }
    ~Socket() { close(fd); }
    Socket(const Socket&)=delete;
    Socket& operator=(const Socket&)=delete;
    int port() const { return boundPort; }

    std::optional<Datagram> read() {
        sockaddr_in endpoint{};
        socklen_t size=sizeof(endpoint);
        const auto bytes=recvfrom(fd,buffer.data(),buffer.size(),0,reinterpret_cast<sockaddr*>(&endpoint),&size);
        if (bytes<0) return std::nullopt;
        return Datagram{std::string_view(buffer.data(),static_cast<std::size_t>(bytes)),endpoint};
    }
    void send(std::string_view data,const sockaddr_in& endpoint) {
        (void)sendto(fd,data.data(),data.size(),0,reinterpret_cast<const sockaddr*>(&endpoint),sizeof(endpoint));
    }
private:
    int fd{-1},boundPort{};
    std::array<char,129> buffer{};
};

struct Peer {
    sockaddr_in endpoint{};
    int slot{-1}, sequence{}, lastTick{}, lastInputTick{};
    std::string nonce;
};

bool same_endpoint(const sockaddr_in& a,const sockaddr_in& b) {
    return a.sin_addr.s_addr==b.sin_addr.s_addr && a.sin_port==b.sin_port;
}

struct Counters {
    int accepted{}, malformed{}, stale{}, version{}, expired{}, joins{}, spectators{}, late{};
    long long peakUpdateUs{};
};

class Lobby {
public:
    explicit Lobby(const Options& config):
        opts(config), match(read_arena(opts.content/(opts.map+".arena")),opts.rules),
        wire(opts.bind,opts.port) {
        if (!opts.replay.empty()) {
            temporary=opts.replay.string()+".partial";
            if (std::filesystem::exists(opts.replay) || std::filesystem::exists(temporary))
                throw std::runtime_error("recording destination exists");
            replay.open(temporary,std::ios::binary);
            if (!replay) throw std::runtime_error("cannot open recording");
            replay<<"RFREPLAY 1 "<<opts.map<<' '<<match.arena.revision<<' '<<mode_name(opts.rules.mode)
                  <<' '<<opts.rules.seconds<<' '<<opts.rules.target<<'\n';
        }
        refill();
    }

    void run() {
        using namespace std::chrono;
        using clock=steady_clock;
        std::cout<<"READY "<<wire.port()<<' '<<opts.map<<' '<<match.arena.revision<<'\n'<<std::flush;
        auto next=clock::now();
        while (!stopped && (!opts.exitTicks || match.tick<opts.exitTicks)) {
            const auto started=clock::now();
            for (int count=0;count<128;++count) {
                const auto request=wire.read();
                if (!request) break;
                handle(*request);
            }
            maintain();
            if (opts.rotate && match.phase==Phase::result && match.tick-match.phaseSince>=hz*2) restart();
            match.advance();
            if (replay.is_open()) {
                if (match.tick>21600) throw std::runtime_error("recording hit its 12-minute limit");
                replay<<match.snapshot(-1,0,true)<<'\n';
                if (!replay) throw std::runtime_error("recording write failed");
                if (match.phase==Phase::result) {
                    replay.close();
                    if (!replay) throw std::runtime_error("recording close failed");
                    std::filesystem::rename(temporary,opts.replay);
                }
            }
            if (match.tick%2==0 || match.phase==Phase::result) {
                for (const auto& peer:peers) wire.send(match.snapshot(peer.slot,peer.sequence),peer.endpoint);
            }
            const auto spent=duration_cast<microseconds>(clock::now()-started).count();
            counters.peakUpdateUs=std::max(counters.peakUpdateUs,static_cast<long long>(spent));
            if (spent>33333) ++counters.late;
            next+=nanoseconds(1000000000/hz);
            if (next+milliseconds(100)<clock::now()) next=clock::now();
            std::this_thread::sleep_until(next);
        }
        if (replay.is_open()) {
            replay.close();
            std::cerr<<"RECORD_INCOMPLETE "<<temporary.string()<<'\n';
        }
        std::cout<<"SUMMARY "<<match.tick<<' '<<match.scoreA<<' '<<match.scoreB<<' '<<match.winner
                 <<' '<<counters.accepted<<' '<<counters.malformed<<' '<<counters.stale
                 <<' '<<counters.version<<' '<<counters.expired<<' '<<counters.joins
                 <<' '<<counters.spectators<<' '<<counters.late<<' '<<counters.peakUpdateUs<<'\n';
    }
private:
    Options opts;
    Match match;
    Socket wire;
    std::vector<Peer> peers;
    std::ofstream replay;
    std::filesystem::path temporary;
    Counters counters;

    void restart() {
        const int tick=match.tick;
        Match next(match.arena,opts.rules);
        next.tick=tick;
        next.phaseSince=tick;
        for (const auto& peer:peers) if (peer.slot>=0) next.add(peer.slot,false);
        match=std::move(next);
        refill();
    }

    void refill() {
        int active=0;
        for (const auto& p:match.players) if (p.active) ++active;
        for (int slot=0;active<opts.bots && slot<slots;++slot) {
            if (!match.players[slot].active) {
                match.add(slot,true);
                ++active;
            }
        }
    }

    void erase(std::vector<Peer>::iterator peer) {
        if (peer->slot>=0) {
            // A grenade cannot transfer ownership to the replacement in a freed slot.
            const int slot=peer->slot;
            std::erase_if(match.grenades,[&](const Grenade& g){return g.player==slot;});
            match.remove(slot);
        }
        peers.erase(peer);
        if (match.phase!=Phase::result) refill();
    }

    void maintain() {
        for (std::size_t i=peers.size();i>0;--i) {
            auto peer=peers.begin()+static_cast<std::ptrdiff_t>(i-1);
            const int silence=match.tick-peer->lastTick;
            if (silence>hz*7) {
                ++counters.expired;
                erase(peer);
            } else if (peer->slot>=0 && match.tick-peer->lastInputTick>hz/2) {
                match.players[peer->slot].input.across=0;
                match.players[peer->slot].input.ahead=0;
                match.players[peer->slot].input.buttons=0;
            }
        }
    }

    int assign() const {
        std::array<int,2> human{},total{};
        for (const auto& p:match.players) {
            if (!p.active) continue;
            ++total[p.team];
            if (!p.bot) ++human[p.team];
        }
        int team=human[0]==human[1] ? (total[0]<=total[1] ? 0 : 1) : (human[0]<human[1] ? 0 : 1);
        for (int attempt=0;attempt<2;++attempt) {
            int replacement=-1;
            for (int slot=team;slot<slots;slot+=2) {
                if (!match.players[slot].active) return slot;
                if (match.players[slot].bot) replacement=slot;
            }
            if (replacement>=0) return replacement;
            team=1-team;
        }
        return -1;
    }

    void reject(const Datagram& request,std::string_view reason) {
        wire.send(reason,request.endpoint);
    }

    void join(const Datagram& request,std::vector<Peer>::iterator known) {
        std::istringstream data{std::string(request.data)};
        std::string command,version,code,role,revision,nonce,extra;
        if (!(data>>command>>version>>code>>role>>revision>>nonce) || data>>extra ||
            (role!="P" && role!="O") || !identifier(nonce)) {
            ++counters.malformed;
            return;
        }
        if (code!=opts.code) {
            reject(request,"E code");
            return;
        }
        if (version!="1" || (revision!="0" && revision!=match.arena.revision)) {
            ++counters.version;
            reject(request,"E version");
            return;
        }
        if (known!=peers.end()) {
            if (known->nonce!=nonce) return;
            known->lastTick=match.tick;
            wire.send(match.snapshot(known->slot,known->sequence),request.endpoint);
            return;
        }
        if (peers.size()>=24) {
            reject(request,"E full");
            return;
        }
        const int slot=role=="O" ? -1 : assign();
        if (role=="P" && (slot<0 || match.phase==Phase::result ||
                          (opts.rules.mode==Mode::drill &&
                           std::any_of(peers.begin(),peers.end(),[](const Peer& p){return p.slot>=0;})))) {
            reject(request,match.phase==Phase::result ? "E ended" : "E full");
            return;
        }
        if (slot>=0) {
            std::erase_if(match.grenades,[&](const Grenade& g){return g.player==slot;});
            match.add(slot,false);
            ++counters.joins;
        } else ++counters.spectators;
        peers.push_back({request.endpoint,slot,0,match.tick,match.tick,nonce});
        refill();
        wire.send(match.snapshot(slot,0),request.endpoint);
    }

    void handle(const Datagram& request) {
        if (request.data.size()>128 || request.data.empty()) {
            ++counters.malformed;
            return;
        }
        auto peer=std::find_if(peers.begin(),peers.end(),[&](const Peer& candidate) {
            return same_endpoint(candidate.endpoint,request.endpoint);
        });
        if (request.data.starts_with("J ")) {
            join(request,peer);
            return;
        }
        if (peer==peers.end()) return;
        if (request.data=="B") {
            erase(peer);
            return;
        }
        if (request.data=="K") {
            peer->lastTick=match.tick;
            return;
        }
        Input input;
        if (peer->slot<0 || !parse_input(request.data,input) || input.seen>match.tick+2) {
            ++counters.malformed;
        } else if (input.sequence<=peer->sequence) {
            ++counters.stale;
        } else {
            peer->sequence=input.sequence;
            peer->lastTick=match.tick;
            peer->lastInputTick=match.tick;
            match.players[peer->slot].input=input;
            ++counters.accepted;
        }
    }
};

void self_test(const Arena& arena) {
    Input input;
    const auto check=[](bool ok, std::string_view label) {
        if (!ok) throw std::runtime_error("self-test failed: "+std::string(label));
    };
    check(parse_input("I 1 0 -18000 8500 100 -100 15 5",input),"profile edges");
    const auto accepted=input;
    check(!parse_input("I 2 0 0 0 101 0 0 0",input) && input.sequence==accepted.sequence,
          "reject profile without changing output");
    check(!parse_input("I 2 0 0 0 0 0 0",input),"truncate input");
    check(!parse_input("I 2 0 0 0 0 0 0 9",input),"gear ID");
    const Box solid{{2,0,-1},{3,2,1},"test"};
    check(std::abs(ray_box({0,1,0},{4,0,0},solid)-.5f)<.0001f,"nearest ray impact");
    check(ray_box({0,3,0},{4,0,0},solid)>1,"parallel miss");
    Motion a{}, b=a;
    const Input run{1,0,9000,0,0,100,0,-1};
    for (int i=0;i<18;++i) { move(arena,{solid},a,run); move(arena,{solid},b,run); }
    check(a.feet.x<1.682f && a.feet.x>1.55f && a.feet.x==b.feet.x,"sweep and deterministic update");
    auto jump=run;
    jump.buttons=Jump;
    move(arena,{},a,jump);
    check(a.feet.y>.1f && !a.ground,"ground jump");
    Match timed(arena,Rules{Mode::control,3,5});
    timed.add(0,false);
    timed.add(1,false);
    for (int tick=0;tick<180;++tick) timed.advance();
    check(timed.phase==Phase::result && timed.winner==-1,"scoreless timeout");
    Match drill(arena,Rules{Mode::drill,30,1});
    drill.add(0,false);
    for (int i=0;i<90;++i) drill.advance();
    drill.players[0].motion.feet=arena.pad;
    for (int i=0;i<30;++i) drill.advance();
    check(drill.phase==Phase::result && drill.scoreA==1 && drill.winner==0,"completed drill");
    std::cout<<"SELF_TEST_OK\n";
}
}
}

int main(int argc,char** argv) {
    try {
        auto config=rf::options(argc,argv);
        if (config.action=="--help") {
            std::cout<<"relayfront-server [--content DIR] [--map ID] [--mode drill|control|capture|free]\n"
                     <<"  [--bind IPv4] [--port N] [--code WORD] [--bots N] [--seconds N]\n"
                     <<"  [--target N] [--skill 0..2] [--seed N] [--record FILE | --rotate] [--exit-ticks N]\n"
                     <<"  [--validate | --self-test]\n";
            return 0;
        }
        if (config.action=="--validate") {
            int count=0;
            for (const auto& entry:std::filesystem::directory_iterator(config.content)) {
                if (entry.path().extension()!=".arena") continue;
                if (!rf::identifier(entry.path().stem().string())) throw std::runtime_error("invalid arena filename");
                const auto map=rf::read_arena(entry.path());
                std::cout<<"MAP_OK "<<map.id<<' '<<map.revision<<' '<<map.nav.size()<<'\n';
                ++count;
            }
            if (count==0) throw std::runtime_error("no arenas found");
            return 0;
        }
        if (config.action=="--self-test") {
            rf::self_test(rf::read_arena(config.content/(config.map+".arena")));
            return 0;
        }
        std::signal(SIGINT,rf::stop);
        std::signal(SIGTERM,rf::stop);
        rf::Lobby lobby(config);
        lobby.run();
        return 0;
    } catch (const std::exception& error) {
        std::cerr<<"ERROR "<<error.what()<<'\n';
        return 1;
    }
}
