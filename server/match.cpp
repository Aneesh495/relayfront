#include "match.hpp"

#include <charconv>
#include <climits>
#include <iomanip>
#include <limits>
#include <sstream>
#include <stdexcept>

namespace rf {
namespace {
struct Gear {
    int damage, cooldown, reach, rays, spread;
};

constexpr std::array<Gear,6> gear{{
    {24,5,46,1,0}, {38,10,34,1,0}, {13,16,16,5,235},
    {68,54,0,0,0}, {0,110,0,0,0}, {0,195,0,0,0}
}};

int centidegrees(float radians) { return int(std::lround(radians*18000/pi)); }
int centi(float f) { return int(std::lround(f*100)); }
int wrap_yaw(int yaw) { return (yaw+54000)%36000-18000; }

Vec eye(const Player& p) {
    return p.motion.feet+Vec{0,p.sliding ? .94f : 1.56f,0};
}

std::vector<Box> solids_of(const std::vector<Barrier>& barriers) {
    std::vector<Box> boxes;
    boxes.reserve(barriers.size());
    for (const auto& barrier:barriers) boxes.push_back(barrier.box);
    return boxes;
}

Box body(const Pose& p) {
    return {p.point-Vec{.37f,0,.37f},p.point+Vec{.37f,p.sliding ? crouched : standing,.37f},{}};
}

bool ally(const Rules& rules, const Player& a, const Player& b) {
    return rules.mode!=Mode::free && a.team==b.team;
}

int nearest_spawn(const Arena& arena, const Player& p, const std::array<Player,slots>& players) {
    float best=-1;
    int selection=0;
    for (std::size_t i=0;i<arena.spawns.size();++i) {
        const auto& candidate=arena.spawns[i];
        if (candidate.team!=p.team) continue;
        float clearance=1e5f;
        for (const auto& other:players) {
            if (!other.active || other.id==p.id || other.hp<=0) continue;
            const float weight=other.team==p.team ? 12.f : 1.f;
            clearance=std::min(clearance,distance_flat(candidate.feet,other.motion.feet)*weight);
        }
        const float tie=float((i+arena.spawns.size()-p.id%arena.spawns.size())%arena.spawns.size())*.0001f;
        if (clearance+tie>best) {
            selection=int(i);
            best=clearance+tie;
        }
    }
    return selection;
}
}

Mode parse_mode(std::string_view name) {
    if (name=="drill") return Mode::drill;
    if (name=="control") return Mode::control;
    if (name=="capture") return Mode::capture;
    if (name=="free") return Mode::free;
    throw std::runtime_error("unknown mode");
}

std::string_view mode_name(Mode mode) {
    switch (mode) {
        case Mode::drill: return "drill";
        case Mode::control: return "control";
        case Mode::capture: return "capture";
        case Mode::free: return "free";
    }
    return "invalid";
}

Match::Match(Arena map, Rules config):arena(std::move(map)),rules(config),cell(arena.pad) {
    for (int i=0;i<slots;++i) noise[i]=(0x9e3779b9u*std::uint32_t(i+1))^rules.seed;
}

void Match::emit(int kind,int actor,int value,Vec point) {
    if (events.size()==10) events.pop_front();
    events.push_back({++serial,tick,kind,actor,value,point});
}

void Match::spawn(Player& player) {
    const auto& spot=arena.spawns[nearest_spawn(arena,player,players)];
    player.motion={spot.feet,{},true,0,false};
    player.hp=100;
    player.gear=0;
    player.owned=3;
    player.protect=tick+45;
    player.respawn=0;
    player.cooldown=tick+6;
    player.input.yaw=spot.yaw;
    player.input.pitch=0;
    player.previousButtons=0;
    player.nextNav=-1;
}

void Match::add(int slot,bool bot) {
    if (players.at(slot).active) remove(slot);
    Player fresh{};
    fresh.id=slot;
    fresh.team=slot%2;
    fresh.active=true;
    fresh.bot=bot;
    players[slot]=fresh;
    spawn(players[slot]);
}

void Match::remove(int slot) {
    if (carrier==slot) {
        cell=players[slot].motion.feet;
        carrier=-1;
        cellReturn=tick+hz*12;
    }
    players.at(slot)=Player{};
}

void Match::damage(Player& source,Player& target,int amount) {
    if (phase!=Phase::live || target.hp<=0 || tick<target.protect) return;
    target.hp=std::max(0,target.hp-amount);
    emit(2,target.id,amount,target.motion.feet);
    if (target.hp>0) return;
    ++source.kills;
    ++target.deaths;
    target.respawn=tick+hz*3;
    emit(3,source.id,target.id,target.motion.feet);
    if (carrier==target.id) {
        cell=target.motion.feet;
        carrier=-1;
        cellReturn=tick+hz*12;
    }
}

void Match::use_gear(Player& player) {
    const auto weapon=gear[player.gear];
    const Vec origin=eye(player);
    const Vec direction=forward(player.input.yaw,player.input.pitch);
    auto solids=solids_of(barriers);
    if (player.gear==3 && grenades.size()>=32) return;
    if (player.gear==4) {
        if (barriers.size()>=24) return;
        const Vec horizontal=forward(player.input.yaw);
        Vec point=player.motion.feet+horizontal*2.7f;
        if (ray_solid(arena,solids,player.motion.feet+Vec{0,.6f,0},horizontal*2.9f)<=1 ||
            distance_flat(point,arena.pad)<arena.padRadius+1.6f ||
            std::any_of(arena.homes.begin(),arena.homes.end(),[&](Vec home) {
                return distance_flat(point,home)<3;
            })) return;
        point.y=floor_height(arena,point,.5f);
        const bool across=std::abs(horizontal.z)>std::abs(horizontal.x);
        const Vec extent=across ? Vec{1.25f,0,.23f} : Vec{.23f,0,1.25f};
        const Box newWall{point-extent,point+extent+Vec{0,1.6f,0},"foam"};
        for (const auto& target:players) {
            if (!target.active || target.hp==0) continue;
            const Vec feet=target.motion.feet;
            if (feet.x>newWall.low.x-radius && feet.x<newWall.high.x+radius &&
                feet.z>newWall.low.z-radius && feet.z<newWall.high.z+radius &&
                feet.y<newWall.high.y && feet.y+standing>newWall.low.y) return;
        }
        // Reject a wall whose ends cross static geometry.
        if (ray_solid(arena,solids,point+Vec{0,.8f,0}-extent,extent*2)<=1) return;
        barriers.push_back({newWall,tick+hz*8});
    }
    player.cooldown=tick+weapon.cooldown;
    emit(1,player.id,player.gear,origin);
    if (player.gear==3) {
        grenades.push_back({origin,direction*13.f+Vec{0,3.5f,0},player.id,tick+hz*2});
    }
    if (player.gear==5) {
        for (auto& teammate:players) {
            if (teammate.active && teammate.hp>0 && (player.id==teammate.id || ally(rules,player,teammate)) &&
                distance_flat(teammate.motion.feet,player.motion.feet)<5 &&
                ray_solid(arena,solids,origin,eye(teammate)-origin)>1) {
                teammate.hp=std::min(100,teammate.hp+32);
                emit(9,teammate.id,teammate.hp,teammate.motion.feet);
            }
        }
    }
    const int rewind=std::clamp(player.input.seen,tick-6,tick);
    const auto historyIndex=std::size_t(std::max(0,rewind))%history.size();
    std::array<int,slots> damageBySlot{};
    std::optional<Vec> impact;
    int impactTarget=-1;
    for (int ray=0;ray<weapon.rays;++ray) {
        const int shift=(ray-weapon.rays/2)*weapon.spread;
        const Vec delta=forward(player.input.yaw+shift,player.input.pitch+
                                (weapon.rays==1 ? 0 : ((ray%2)*2-1)*100))*float(weapon.reach);
        float closest=ray_solid(arena,solids,origin,delta);
        int hit=-1;
        for (const auto& target:players) {
            if (!target.active || target.hp<=0 || tick<target.protect || target.id==player.id ||
                ally(rules,player,target)) continue;
            Pose pose{target.motion.feet,target.hp,target.protect,target.team,true,target.sliding};
            const auto old=history[historyIndex][target.id];
            if (!player.bot && historyTick[historyIndex]==rewind && old.present &&
                old.hp>0 && old.protect==target.protect) pose=old;
            const float at=ray_box(origin,delta,body(pose));
            if (at<=1 && at<closest) {
                closest=at;
                hit=target.id;
            }
        }
        if (hit>=0) damageBySlot[hit]+=weapon.damage;
        if (closest<=1 && (!impact || shift==0)) {
            impact=origin+delta*closest;
            impactTarget=hit;
        }
    }
    for (int id=0;id<slots;++id) {
        if (damageBySlot[id]) damage(player,players[id],damageBySlot[id]);
    }
    if (impact) emit(10,player.id,impactTarget,*impact);
}

void Match::handle_projectiles(const std::vector<Box>& solids) {
    for (auto& grenade:grenades) {
        grenade.speed.y-=14*dt;
        for (int axis=0;axis<3;++axis) {
            Vec delta;
            float* component=axis==0 ? &grenade.speed.x : axis==1 ? &grenade.speed.y : &grenade.speed.z;
            if (axis==0) delta.x=*component*dt;
            if (axis==1) delta.y=*component*dt;
            if (axis==2) delta.z=*component*dt;
            const float contact=ray_solid(arena,solids,grenade.point,delta);
            grenade.point+=delta*std::clamp(contact-.02f,0.f,1.f);
            if (contact<=1) *component*= -.65f;
        }
        if (tick<grenade.fuse) continue;
        emit(7,grenade.player,0,grenade.point);
        auto& source=players[grenade.player];
        if (!source.active) continue;
        for (auto& target:players) {
            if (!target.active || target.hp<=0 || target.id==source.id || ally(rules,source,target)) continue;
            auto delta=eye(target)-grenade.point;
            if (delta.length()<4.6f && ray_solid(arena,solids,grenade.point,delta)>1)
                damage(source,target,int(gear[3].damage*(1.f-delta.length()/6.0f)));
        }
    }
    std::erase_if(grenades,[&](const Grenade& g){return tick>=g.fuse;});
}

int Match::choose_node(Vec from,Vec goal,const std::vector<Box>& solids) const {
    const auto clear=[&](Vec a,Vec b) {
        const Vec start=a+Vec{0,.85f,0};
        return ray_solid(arena,solids,start,b-a)>1;
    };
    const auto count=arena.nav.size();
    std::vector<float> cost(count,1e6f);
    std::vector<bool> closed(count,false);
    for (std::size_t i=0;i<count;++i) {
        if (clear(arena.nav[i],goal)) cost[i]=distance_flat(arena.nav[i],goal);
    }
    for (std::size_t visit=0;visit<count;++visit) {
        int node=-1;
        for (std::size_t i=0;i<count;++i) {
            if (!closed[i] && (node<0 || cost[i]<cost[node])) node=int(i);
        }
        if (node<0 || cost[node]>=1e6f) break;
        closed[node]=true;
        for (int neighbor:arena.links[node]) {
            if (!clear(arena.nav[node],arena.nav[neighbor])) continue;
            cost[neighbor]=std::min(cost[neighbor],cost[node]+distance_flat(arena.nav[node],arena.nav[neighbor]));
        }
    }
    int best=-1;
    float bestCost=1e6f;
    for (std::size_t i=0;i<count;++i) {
        const float distance=distance_flat(from,arena.nav[i]);
        if (distance<.65f || cost[i]+distance>=bestCost || !clear(from,arena.nav[i])) continue;
        best=int(i);
        bestCost=cost[i]+distance;
    }
    return best;
}

Input Match::bot_input(Player& p,const std::vector<Box>& solids) {
    Vec goal=arena.pad;
    const Player* enemy=nullptr;
    float nearest=23.f+rules.skill*5.f;
    for (const auto& target:players) {
        if (!target.active || target.hp<=0 || target.id==p.id || ally(rules,p,target)) continue;
        const auto gap=eye(target)-eye(p);
        if (gap.length()<nearest && ray_solid(arena,solids,eye(p),gap)>1) {
            enemy=&target;
            nearest=gap.length();
        }
    }
    if (rules.mode==Mode::capture) {
        if (carrier==p.id) goal=arena.homes[p.team];
        else if (carrier<0) goal=cell;
        else {
            goal=players[carrier].motion.feet;
            if (players[carrier].team==p.team && p.id%4!=p.team) {
                const auto route=(arena.homes[p.team]-goal).unit();
                goal+=route*3.f;
            }
        }
    } else if (rules.mode==Mode::control && p.id%4!=p.team && !rules.chaseOnly) {
        const float side=p.team==0 ? -1.f : 1.f;
        const Vec support=arena.pad+Vec{side*1.45f,0,-side*arena.padRadius*.48f};
        if (distance_flat(p.motion.feet,arena.pad)<9) goal=support;
    }
    if (rules.mode==Mode::free || rules.chaseOnly) {
        if (enemy) goal=enemy->motion.feet;
        else goal=arena.nav[(p.id*3+tick/(hz*5))%arena.nav.size()];
    }
    const Vec from=p.motion.feet;
    Vec target=goal;
    if (ray_solid(arena,solids,eye(p),target-from)<=1) {
        if (p.nextNav<0 || tick%12==p.id%12 ||
            distance_flat(from,arena.nav[p.nextNav])<.8f)
            p.nextNav=choose_node(from,goal,solids);
        if (p.nextNav>=0) target=arena.nav[p.nextNav];
    }
    const Vec walk=target-from;
    const Vec aim=enemy ? eye(*enemy)-eye(p) : walk;
    auto& random=noise[p.id];
    random=random*1664525u+1013904223u;
    const int spread=(2-rules.skill)*int((random>>21)%401)-200*(2-rules.skill);
    const int yaw=aim.flat()>.02f ? wrap_yaw(centidegrees(std::atan2(aim.x,-aim.z))+spread) : p.input.yaw;
    const int pitch=std::clamp(centidegrees(std::atan2(aim.y,std::max(.01f,aim.flat()))),-8500,8500);
    const Vec f=forward(yaw);
    const Vec right{-f.z,0,f.x};
    const Vec travel=walk.flat()>.75f ? Vec{walk.x,0,walk.z}.unit() : Vec{};
    int selection=0;
    if (enemy && nearest<9 && (p.owned&(1<<2))) selection=2;
    else if (p.owned&(1<<1)) selection=1;
    const bool engage=enemy && nearest<(selection==2 ? 11.f : 38.f);
    return {0,tick,yaw,pitch,int(right.dot(travel)*100),int(f.dot(travel)*100),engage ? int(Fire) : 0,selection};
}

void Match::handle_objective() {
    present=0;
    for (const auto& p:players) {
        if (p.active && p.hp>0 && on_pad(p.motion.feet,arena)) present|=1<<p.team;
    }
    if (rules.mode==Mode::control || rules.mode==Mode::drill) {
        const int next=present==1 ? 0 : present==2 ? 1 : -1;
        if (next!=owner) progress=0;
        owner=next;
        if (owner>=0 && ++progress==hz) {
            progress=0;
            if (owner==0) ++scoreA;
            else ++scoreB;
            emit(4,owner,1,arena.pad);
        }
    } else if (rules.mode==Mode::capture) {
        if (carrier>=0) {
            const auto& player=players[carrier];
            cell=player.motion.feet;
            if (distance_flat(cell,arena.homes[player.team])<=1.5f &&
                std::abs(cell.y-arena.homes[player.team].y)<1.4f) {
                if (player.team==0) ++scoreA;
                else ++scoreB;
                emit(4,player.team,1,cell);
                carrier=-1;
                cell=arena.pad;
                cellReturn=0;
            }
        } else {
            if (cellReturn && tick>=cellReturn) {
                cell=arena.pad;
                cellReturn=0;
            }
            const Player* candidate=nullptr;
            float best=1.15f;
            for (const auto& p:players) {
                if (!p.active || p.hp<=0) continue;
                const float distance=(p.motion.feet-cell).length();
                if (distance<best) {
                    best=distance;
                    candidate=&p;
                }
            }
            if (candidate) {
                carrier=candidate->id;
                cellReturn=0;
                emit(5,carrier,0,cell);
            }
        }
    }
}

void Match::evaluate() {
    const bool timeout=tick-phaseSince>=rules.seconds*hz;
    if (rules.mode==Mode::free) {
        int best=-1, leader=-1;
        for (const auto& p:players) {
            if (!p.active) continue;
            if (p.kills>best) {
                best=p.kills;
                leader=p.id;
            } else if (p.kills==best) leader=-1;
        }
        if (!timeout && best<rules.target) return;
        winner=leader;
    } else {
        if (!timeout && std::max(scoreA,scoreB)<rules.target) return;
        winner=scoreA==scoreB ? -1 : (scoreA>scoreB ? 0 : 1);
    }
    phase=Phase::result;
    phaseSince=tick;
    emit(8,winner,0,arena.pad);
}

void Match::advance() {
    ++tick;
    if (phase==Phase::result) return;
    if (phase==Phase::warmup && tick-phaseSince==hz*3) {
        phase=Phase::live;
        phaseSince=tick;
        for (auto& player:players) if (player.active) spawn(player);
    }
    std::erase_if(barriers,[&](const Barrier& b){return tick>=b.until;});
    const auto solids=solids_of(barriers);
    for (auto& p:players) {
        if (!p.active) continue;
        if (p.hp<=0 && tick>=p.respawn) spawn(p);
        if (p.hp<=0) continue;
        if (p.bot) p.input=bot_input(p,solids);
        if (p.input.gear>=0 && (p.owned&(1<<p.input.gear))) p.gear=p.input.gear;
        Input movement=p.input;
        movement.buttons&=~(p.previousButtons&Jump);
        p.sliding=p.input.buttons&Crouch;
        move(arena,solids,p.motion,movement);
        p.previousButtons=p.input.buttons;
    }
    const auto index=std::size_t(tick)%history.size();
    historyTick[index]=tick;
    for (const auto& p:players) {
        if (!p.active) continue;
        history[index][p.id]={p.motion.feet,p.hp,p.protect,p.team,true,p.sliding};
    }
    for (int i=0;i<slots;++i) if (!players[i].active) history[index][i]=Pose{};
    if (phase!=Phase::live) return;
    for (auto& p:players) {
        if (!p.active || p.hp<=0) continue;
        for (std::size_t i=0;i<arena.pickups.size();++i) {
            const auto& pickup=arena.pickups[i];
            if (tick>=pickupReady[i] && !(p.owned&(1<<pickup.gear)) &&
                (p.motion.feet-pickup.point).length()<1.05f) {
                p.owned |= 1<<pickup.gear;
                pickupReady[i]=tick+hz*12;
                emit(6,p.id,pickup.gear,pickup.point);
            }
        }
        if ((p.input.buttons&(Fire|Use)) && tick>=p.cooldown)
            use_gear(p);
    }
    handle_projectiles(solids);
    handle_objective();
    evaluate();
}

std::string Match::snapshot(int self,int ack,bool precision) const {
    int remains=0;
    if (phase==Phase::warmup) remains=hz*3-(tick-phaseSince);
    else if (phase==Phase::live) remains=std::max(0,rules.seconds*hz-(tick-phaseSince));
    const auto vec=[&](std::ostream& out,Vec p) {
        if (precision)
            out<<std::fixed<<std::setprecision(2)<<p.x*100<<','<<p.y*100<<','<<p.z*100;
        else
            out<<centi(p.x)<<','<<centi(p.y)<<','<<centi(p.z);
    };
    std::ostringstream out;
    out<<"S 1 "<<tick<<' '<<ack<<' '<<self<<' '<<int(phase)<<' '<<mode_name(rules.mode)<<' '
       <<remains<<' '<<scoreA<<' '<<scoreB<<' '<<owner<<' '<<present<<' '<<winner<<' '
       <<arena.id<<' '<<arena.revision<<' '<<carrier<<' '<<rules.target<<' '<<progress<<' ';
    vec(out,cell);
    out<<'|';
    for (const auto& p:players) {
        if (!p.active) continue;
        out<<p.id<<','<<p.team<<','<<p.hp<<','<<p.gear<<','<<p.owned<<','<<p.input.yaw<<','
           <<p.kills<<','<<p.deaths<<','<<int(p.bot)<<','<<int(p.sliding)<<',';
        vec(out,p.motion.feet);
        out<<';';
    }
    out<<'|';
    for (const auto& b:barriers) {
        vec(out,b.box.low); out<<','; vec(out,b.box.high); out<<';';
    }
    out<<'|';
    for (const auto& event:events) {
        out<<event.serial<<','<<event.tick<<','<<event.kind<<','<<event.actor<<','<<event.value<<',';
        vec(out,event.point); out<<';';
    }
    out<<'|';
    for (std::size_t i=0;i<arena.pickups.size();++i) if (pickupReady[i]<=tick) out<<i<<',';
    out<<'|';
    for (const auto& projectile:grenades) {
        vec(out,projectile.point); out<<';';
    }
    return out.str();
}

bool parse_input(std::string_view message,Input& input) {
    if (!message.starts_with("I ") || message.size()>96) return false;
    message.remove_prefix(2);
    Input candidate;
    for (int* field:{&candidate.sequence,&candidate.seen,&candidate.yaw,&candidate.pitch,
                    &candidate.across,&candidate.ahead,&candidate.buttons,&candidate.gear}) {
        auto end=message.find(' ');
        auto token=message.substr(0,end);
        const auto parsed=std::from_chars(token.data(),token.data()+token.size(),*field);
        if (parsed.ec!=std::errc{} || parsed.ptr!=token.data()+token.size()) return false;
        if (field!=&candidate.gear && end==std::string_view::npos) return false;
        if (field==&candidate.gear && end!=std::string_view::npos) return false;
        if (end!=std::string_view::npos) message.remove_prefix(end+1);
    }
    if (candidate.sequence<1 || candidate.sequence>INT_MAX-1024 || candidate.seen<0 ||
        candidate.yaw< -18000 || candidate.yaw>17999 || candidate.pitch< -8500 || candidate.pitch>8500 ||
        candidate.across< -100 || candidate.across>100 || candidate.ahead< -100 || candidate.ahead>100 ||
        candidate.buttons<0 || candidate.buttons>15 || candidate.gear< -1 || candidate.gear>5) return false;
    input=candidate;
    return true;
}
}
