#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <vector>

namespace rf {
constexpr int hz = 30;
constexpr float dt = 1.0f / hz;
constexpr float pi = 3.14159265358979323846f;
constexpr float radius = .32f;
constexpr float standing = 1.72f;
constexpr float crouched = 1.08f;

struct Vec {
    float x{}, y{}, z{};
    Vec operator+(Vec b) const { return {x+b.x, y+b.y, z+b.z}; }
    Vec operator-(Vec b) const { return {x-b.x, y-b.y, z-b.z}; }
    Vec operator*(float scale) const { return {x*scale, y*scale, z*scale}; }
    Vec& operator+=(Vec b) { return *this = *this + b; }
    float dot(Vec b) const { return x*b.x+y*b.y+z*b.z; }
    float length() const { return std::sqrt(dot(*this)); }
    float flat() const { return std::hypot(x,z); }
    Vec unit() const { const float n=length(); return n > 1e-6f ? *this*(1/n) : Vec{}; }
};

struct Box {
    Vec low, high;
    std::string surface;
};

struct Ramp {
    Box bounds;
    std::string axis;
};

struct Spawn {
    int team{};
    Vec feet;
    int yaw{};
};

struct Pickup {
    int gear{};
    Vec point;
};

struct Arena {
    std::string id, title, palette, revision;
    float width{}, depth{};
    Vec pad;
    float padRadius{};
    std::array<Vec, 2> homes{};
    std::vector<Spawn> spawns;
    std::vector<Box> cover;
    std::vector<Ramp> ramps;
    std::vector<Pickup> pickups;
    std::vector<Vec> nav;
    std::vector<std::vector<int>> links;
};

struct Motion {
    Vec feet, velocity;
    bool ground{true};
    int slide{};
    bool crouchHeld{};
};

enum Button : int { Jump=1, Crouch=2, Fire=4, Use=8 };
struct Input {
    int sequence{}, seen{}, yaw{}, pitch{}, across{}, ahead{}, buttons{}, gear{-1};
};

Arena read_arena(const std::filesystem::path& path);
Vec forward(int yaw, int pitch=0);
float ray_box(Vec origin, Vec delta, const Box& box);
float ray_solid(const Arena& arena, const std::vector<Box>& barriers, Vec origin, Vec delta);
float floor_height(const Arena& arena, Vec feet, float reach);
void move(const Arena& arena, const std::vector<Box>& barriers, Motion& motion, const Input& input);
bool on_pad(Vec feet, const Arena& arena);
float distance_flat(Vec a, Vec b);
}
