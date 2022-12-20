#pragma once

#include "world.hpp"

#include <deque>
#include <string_view>

namespace rf {
constexpr int slots=16;

enum class Mode { drill, control, capture, free };
enum class Phase { warmup, live, result };
Mode parse_mode(std::string_view name);
std::string_view mode_name(Mode mode);

struct Rules {
    Mode mode{Mode::control};
    int seconds{120}, target{30}, skill{1};
    bool chaseOnly{};
    std::uint32_t seed{1};
};

struct Player {
    int id{}, team{}, hp{}, gear{}, owned{}, protect{}, respawn{}, cooldown{}, kills{}, deaths{};
    int previousButtons{}, nextNav{-1};
    bool active{}, bot{}, sliding{};
    Motion motion;
    Input input;
};

struct Barrier {
    Box box;
    int until{};
};

struct Grenade {
    Vec point, speed;
    int player{}, fuse{};
};

struct Event {
    int serial{}, tick{}, kind{}, actor{}, value{};
    Vec point;
};

struct Pose {
    Vec point;
    int hp{}, protect{}, team{};
    bool present{}, sliding{};
};

class Match {
public:
    Match(Arena map, Rules config);
    Arena arena;
    Rules rules;
    std::array<Player,slots> players{};
    Phase phase{Phase::warmup};
    int tick{}, phaseSince{}, scoreA{}, scoreB{}, progress{}, owner{-1}, present{}, winner{-2};
    int carrier{-1}, cellReturn{};
    Vec cell;
    std::vector<Barrier> barriers;
    std::vector<Grenade> grenades;
    std::array<int,16> pickupReady{};
    std::deque<Event> events;

    void add(int slot,bool bot);
    void remove(int slot);
    void advance();
    std::string snapshot(int self, int ack, bool precision=false) const;

private:
    int serial{};
    std::array<std::array<Pose,slots>,7> history{};
    std::array<int,7> historyTick{-1,-1,-1,-1,-1,-1,-1};
    std::array<std::uint32_t,slots> noise{};
    void emit(int kind,int actor,int value,Vec point);
    void spawn(Player& player);
    void damage(Player& source,Player& target,int amount);
    void use_gear(Player& player);
    void handle_projectiles(const std::vector<Box>& solids);
    void handle_objective();
    void evaluate();
    Input bot_input(Player& player,const std::vector<Box>& solids);
    int choose_node(Vec from,Vec goal,const std::vector<Box>& solids) const;
};

bool parse_input(std::string_view message, Input& input);
}
