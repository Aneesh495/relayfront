#include "match.hpp"

#include <algorithm>
#include <climits>
#include <cmath>
#include <iostream>
#include <string_view>

using namespace rf;

int main(int argc,char** argv) {
    if (argc!=5 && argc!=6) return 2;
    const auto map=read_arena(argv[1]);
    const auto mode=parse_mode(argv[2]);
    const auto seed=static_cast<std::uint32_t>(std::stoul(argv[3]));
    const bool chase=std::string_view(argv[4])=="1";
    const int skill=argc==6 ? std::stoi(argv[5]) : 1;
    if (skill<0 || skill>2) return 2;
    Match match(map,Rules{mode,36,200,skill,chase,seed});
    for (int slot=0;slot<8;++slot) match.add(slot,true);
    unsigned pad=0,contest=0,carried=0,escorted=0,attacks=0,pressure=0,stall=0,steer=0;
    unsigned maxTeamHold=0, teamHold=0;
    int lastSerial=0;
    double angleSum=0.0;
    for (int t=0;t<=39*hz;++t) {
        match.advance();
        if (match.phase==Phase::warmup) continue;
        if (match.present) ++pad;
        if (match.present==3) {
            ++contest;
            ++teamHold;
            maxTeamHold=std::max(maxTeamHold,teamHold);
        } else teamHold=0;
        if (match.carrier>=0) {
            ++carried;
            const auto& runner=match.players[match.carrier];
            const auto heading=(map.homes[runner.team]-runner.motion.feet).unit();
            for (const auto& ally:match.players) {
                if (ally.id==runner.id || !ally.active || !ally.hp || ally.team!=runner.team) continue;
                const auto delta=ally.motion.feet-runner.motion.feet;
                if (delta.flat()>=1.0f && delta.flat()<=5.0f && delta.dot(heading)>.4f) {
                    ++escorted;
                    break;
                }
            }
        }
        for (const auto& event:match.events) {
            if (event.serial<=lastSerial) continue;
            if (event.kind==1) ++attacks;
            lastSerial=event.serial;
        }
        for (const auto& bot:match.players) {
            if (!bot.active || !bot.hp) continue;
            if (std::abs(bot.input.ahead)+std::abs(bot.input.across)>20) {
                ++steer;
                if (bot.motion.velocity.flat()<.6f) ++stall;
            }
            if (!(bot.input.buttons&Fire)) continue;
            const auto origin=bot.motion.feet+Vec{0,1.56f,0};
            const auto aim=forward(bot.input.yaw,bot.input.pitch);
            float nearest=38;
            for (const auto& player:match.players) {
                if (!player.active || !player.hp || bot.team==player.team) continue;
                const auto delta=player.motion.feet+Vec{0,1.56f,0}-origin;
                if (delta.length()<nearest && ray_solid(map,{},origin,delta)>1) nearest=delta.length();
            }
            if (nearest==38) continue;
            float bestAngle=180;
            for (const auto& player:match.players) {
                if (!player.active || !player.hp || bot.team==player.team) continue;
                const auto delta=player.motion.feet+Vec{0,1.56f,0}-origin;
                if (delta.length()<=nearest+.0001f && ray_solid(map,{},origin,delta)>1) {
                    const float aligned=std::clamp(delta.unit().dot(aim),-1.f,1.f);
                    bestAngle=std::min(bestAngle,std::acos(aligned)*180/pi);
                }
            }
            if (bestAngle<180) {
                ++pressure;
                angleSum+=bestAngle;
            }
        }
        if (match.phase==Phase::result) break;
    }
    if (match.phase!=Phase::result) return 1;
    int kills=0;
    for (const auto& player:match.players) kills+=player.kills;
    std::cout<<pad<<','<<contest<<','<<maxTeamHold<<','<<carried<<','<<escorted<<','<<steer<<','<<stall<<','
             <<attacks<<','<<pressure<<','<<angleSum<<','<<kills<<','<<match.scoreA<<','<<match.scoreB<<'\n';
}
