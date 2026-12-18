#include "match.hpp"

#include <algorithm>
#include <iostream>
#include <stdexcept>

using namespace rf;
namespace {
void check(bool condition,const char* detail) {
    if (!condition) throw std::runtime_error(detail);
}

Match ready(const Arena& arena) {
    Match match(arena,{Mode::control,120,100});
    match.add(0,false);
    match.add(1,false);
    for (int i=0;i<136;++i) match.advance();
    return match;
}

void place(Player& p,Vec feet) {
    p.motion={feet,{},true,0,false};
    p.input={};
    p.cooldown=0;
    p.hp=100;
}

void fire(Player& p,int gear,int yaw,int tick) {
    p.owned |= 1<<gear;
    p.input={1,tick+1,yaw,0,0,0,Fire,gear};
}

bool event(const Match& match,int code,int source) {
    return std::any_of(match.events.begin(),match.events.end(),[&](const Event& item) {
        return item.kind==code && item.actor==source;
    });
}
}

int main(int argc,char** argv) {
    if (argc!=2) return 2;
    try {
        const auto arena=read_arena(argv[1]);
        for (const auto [weapon,expected]:std::array<std::array<int,2>,3>{{{0,76},{1,62},{2,35}}}) {
            auto match=ready(arena);
            place(match.players[0],{-2,0,0});
            place(match.players[1],{2,0,0});
            fire(match.players[0],weapon,9000,match.tick);
            match.advance();
            check(match.players[1].hp==expected,"pulse or spread damage");
            check(event(match,1,0)&&event(match,10,0),"pulse event");
            std::cout<<"GEAR "<<weapon<<" HP "<<match.players[1].hp<<"\n";
        }
        auto grenade=ready(arena);
        place(grenade.players[0],{-2,0,0});
        place(grenade.players[1],{15,0,0});
        fire(grenade.players[0],3,9000,grenade.tick);
        grenade.advance();
        check(grenade.grenades.size()==1,"projectile emission");
        grenade.players[0].input.buttons=0;
        bool bounced=false;
        while (!grenade.grenades.empty()) {
            grenade.advance();
            if (!grenade.grenades.empty() && grenade.grenades[0].speed.y>0 && grenade.grenades[0].point.y<.4f)
                bounced=true;
        }
        check(bounced && event(grenade,7,0),"projectile bounce and fuse");
        std::cout<<"GEAR 3 BOUNCE "<<bounced<<"\n";
        auto foam=ready(arena);
        place(foam.players[0],{-13,0,0});
        place(foam.players[1],{-8,0,0});
        fire(foam.players[0],4,9000,foam.tick);
        foam.advance();
        check(foam.barriers.size()==1,"foam creation");
        foam.players[0].input.buttons=0;
        const auto origin=foam.players[0].motion.feet+Vec{0,1.35f,0};
        check(ray_solid(arena,{foam.barriers.front().box},origin,{5,0,0})<=1,"foam blocks ray");
        for (int i=0;i<240;++i) foam.advance();
        check(foam.barriers.empty(),"foam expiration");
        std::cout<<"GEAR 4 EXPIRED\n";
        auto patch=ready(arena);
        patch.add(2,false);
        place(patch.players[0],{-5,0,0});
        place(patch.players[2],{-4,0,0});
        place(patch.players[1],{-3,0,0});
        patch.players[2].hp=45;
        patch.players[1].hp=45;
        fire(patch.players[0],5,9000,patch.tick);
        patch.advance();
        check(patch.players[2].hp==77 && patch.players[1].hp==45,"patch affects allies");
        std::cout<<"GEAR 5 ALLY "<<patch.players[2].hp<<" ENEMY "<<patch.players[1].hp<<"\n";
    } catch (const std::exception& error) {
        std::cerr<<error.what()<<'\n';
        return 1;
    }
}
