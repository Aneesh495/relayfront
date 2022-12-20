#include "world.hpp"

#include <fstream>
#include <limits>
#include <sstream>
#include <stdexcept>

namespace rf {
namespace {
bool overlaps(Vec p, float h, const Box& b) {
    return p.x+radius>b.low.x && p.x-radius<b.high.x &&
           p.z+radius>b.low.z && p.z-radius<b.high.z &&
           p.y+h>b.low.y+.001f && p.y<b.high.y-.001f;
}

Vec read_point(std::istream& row, float bound) {
    Vec p;
    if (!(row>>p.x>>p.y>>p.z) || !std::isfinite(p.x+p.y+p.z) ||
        std::abs(p.x)>bound || std::abs(p.y)>bound || std::abs(p.z)>bound)
        throw std::runtime_error("invalid coordinates");
    return p;
}

std::string fingerprint(const std::string& bytes) {
    std::uint32_t digest=2166136261u;
    for (unsigned char byte:bytes) digest=(digest^byte)*16777619u;
    return std::to_string(digest);
}

bool in_arena(const Arena& arena, Vec point, float margin) {
    return std::abs(point.x)<=arena.width-margin &&
           std::abs(point.z)<=arena.depth-margin && point.y>=0 && point.y<=20;
}

void validate(Arena& arena) {
    if (arena.title.empty() || arena.palette.empty() || arena.padRadius<1 || arena.padRadius>6 ||
        !in_arena(arena,arena.pad,arena.padRadius) || arena.spawns.size()<4 ||
        arena.nav.size()<3 || arena.cover.empty() || arena.pickups.empty())
        throw std::runtime_error("missing or invalid required markers");
    for (const auto& box:arena.cover) {
        if (!in_arena(arena,box.low,0) || !in_arena(arena,box.high,0))
            throw std::runtime_error("cover outside arena");
    }
    for (const auto& ramp:arena.ramps) {
        if (!in_arena(arena,ramp.bounds.low,0) || !in_arena(arena,ramp.bounds.high,0))
            throw std::runtime_error("ramp outside arena");
    }
    std::array<int,2> counts{};
    std::array<float,2> nearest{1e6f,1e6f};
    for (const auto& spawn:arena.spawns) {
        if (!in_arena(arena,spawn.feet,1) ||
            std::any_of(arena.cover.begin(),arena.cover.end(),[&](const Box& b) {
                return overlaps(spawn.feet,standing,b);
            }))
            throw std::runtime_error("spawn outside arena or inside cover");
        ++counts[spawn.team];
        nearest[spawn.team]=std::min(nearest[spawn.team],distance_flat(spawn.feet,arena.pad));
    }
    if (counts[0]!=counts[1] || std::abs(nearest[0]-nearest[1])>2.f)
        throw std::runtime_error("unequal team spawn access");
    for (int team=0; team<2; ++team) {
        const auto home=arena.homes[team];
        if (!in_arena(arena,home,1) || distance_flat(home,arena.pad)<arena.padRadius+3 ||
            std::any_of(arena.cover.begin(),arena.cover.end(),[&](const Box& b) {
                return overlaps(home,standing,b);
            }))
            throw std::runtime_error("invalid capture base");
    }
    if (std::abs(distance_flat(arena.homes[0],arena.pad)-
                 distance_flat(arena.homes[1],arena.pad))>2)
        throw std::runtime_error("unequal capture base distances");
    for (const auto& pickup:arena.pickups) {
        if (!in_arena(arena,pickup.point,.5f) ||
            std::any_of(arena.cover.begin(),arena.cover.end(),[&](const Box& b) {
                return overlaps(pickup.point,.6f,b);
            }))
            throw std::runtime_error("pickup outside arena or inside cover");
    }
    std::vector<int> reachable{0};
    for (std::size_t index=0; index<reachable.size(); ++index) {
        for (int edge:arena.links[reachable[index]]) {
            if (std::find(reachable.begin(),reachable.end(),edge)==reachable.end()) reachable.push_back(edge);
        }
    }
    if (reachable.size()!=arena.nav.size()) throw std::runtime_error("disconnected navigation");
    for (std::size_t i=0; i<arena.nav.size(); ++i) {
        if (!in_arena(arena,arena.nav[i],.5f)) throw std::runtime_error("navigation outside arena");
        for (int j:arena.links[i]) {
            const Vec a=arena.nav[i]+Vec{0,.85f,0};
            const Vec b=arena.nav[j]+Vec{0,.85f,0};
            if (ray_solid(arena,{},a,b-a)<=1) throw std::runtime_error("blocked navigation edge");
        }
    }
}

float ramp_top(const Ramp& ramp, Vec feet) {
    const Box& b=ramp.bounds;
    if (feet.x<b.low.x || feet.x>b.high.x || feet.z<b.low.z || feet.z>b.high.z) return -1;
    float ratio;
    if (ramp.axis[1]=='x') ratio=(feet.x-b.low.x)/(b.high.x-b.low.x);
    else ratio=(feet.z-b.low.z)/(b.high.z-b.low.z);
    if (ramp.axis[0]=='-') ratio=1-ratio;
    return b.low.y+(b.high.y-b.low.y)*ratio;
}

float ray_ramp(Vec origin, Vec delta, const Ramp& ramp) {
    const auto& box=ramp.bounds;
    float enter=0, exit=1;
    if (ray_box(origin,delta,box)>1) return 2;
    const bool useX=ramp.axis[1]=='x';
    const float low=useX ? box.low.x : box.low.z;
    const float high=useX ? box.high.x : box.high.z;
    const float rise=(box.high.y-box.low.y)/(high-low);
    const float along=useX ? origin.x : origin.z;
    const float speed=useX ? delta.x : delta.z;
    const float sign=ramp.axis[0]=='+' ? 1.f : -1.f;
    const float base=box.low.y+rise*(sign>0 ? along-low : high-along);
    const auto clip=[&](float gap,float slope) {
        if (std::abs(slope)<1e-7f) return gap<=0;
        if (slope>0) exit=std::min(exit,-gap/slope);
        else enter=std::max(enter,-gap/slope);
        return enter<=exit;
    };
    if (!clip(box.low.x-origin.x,-delta.x) || !clip(origin.x-box.high.x,delta.x) ||
        !clip(box.low.z-origin.z,-delta.z) || !clip(origin.z-box.high.z,delta.z) ||
        !clip(box.low.y-origin.y,-delta.y) || !clip(origin.y-base,delta.y-sign*rise*speed))
        return 2;
    return enter;
}
}

Arena read_arena(const std::filesystem::path& path) {
    if (std::filesystem::file_size(path)>32768) throw std::runtime_error("arena exceeds 32 KiB");
    std::ifstream file(path,std::ios::binary);
    if (!file) throw std::runtime_error("cannot open arena");
    std::string bytes((std::istreambuf_iterator<char>(file)),{});
    std::istringstream source(bytes);
    Arena arena;
    arena.id=path.stem().string();
    arena.revision=fingerprint(bytes);
    std::string line;
    if (!std::getline(source,line) || line!="relayfront 1") throw std::runtime_error("unsupported arena format");
    int lineNumber=1, homeMask=0;
    bool haveBounds=false, havePad=false;
    std::vector<std::pair<int,int>> edges;
    while (std::getline(source,line)) {
        ++lineNumber;
        std::istringstream row(line);
        std::string kind;
        if (!(row>>kind) || kind[0]=='#') continue;
        try {
            if (kind=="name") {
                if (!arena.title.empty() || !std::getline(row>>std::ws,arena.title) || arena.title.size()>48)
                    throw std::runtime_error("invalid title");
                continue;
            }
            if (kind=="palette") {
                if (!arena.palette.empty() || !(row>>arena.palette) ||
                    (arena.palette!="amber" && arena.palette!="ice" && arena.palette!="moss" &&
                     arena.palette!="rust" && arena.palette!="violet" && arena.palette!="ocean"))
                    throw std::runtime_error("invalid palette");
            } else if (kind=="bounds") {
                if (haveBounds || !(row>>arena.width>>arena.depth) ||
                    !std::isfinite(arena.width+arena.depth) ||
                    arena.width<8 || arena.width>64 || arena.depth<8 || arena.depth>64)
                    throw std::runtime_error("invalid bounds");
                haveBounds=true;
            } else if (kind=="pad") {
                if (havePad) throw std::runtime_error("duplicate pad");
                arena.pad=read_point(row,64);
                if (!(row>>arena.padRadius) || !std::isfinite(arena.padRadius))
                    throw std::runtime_error("invalid pad radius");
                havePad=true;
            } else if (kind=="home" || kind=="spawn") {
                int team;
                if (!(row>>team) || team<0 || team>1) throw std::runtime_error("invalid team");
                const auto pos=read_point(row,64);
                if (kind=="home") {
                    if (homeMask&(1<<team)) throw std::runtime_error("duplicate capture base");
                    arena.homes[team]=pos;
                    homeMask |= 1<<team;
                } else {
                    int yaw;
                    if (!(row>>yaw) || yaw< -180 || yaw>180 || arena.spawns.size()>=32)
                        throw std::runtime_error("invalid spawn");
                    arena.spawns.push_back({team,pos,yaw*100});
                }
            } else if (kind=="box" || kind=="ramp") {
                auto low=read_point(row,64);
                auto high=read_point(row,64);
                std::string surface, axis;
                if (!(row>>surface) || (surface!="steel" && surface!="stone" && surface!="stripe" &&
                    surface!="glass" && surface!="moss") || low.x>=high.x || low.y>=high.y || low.z>=high.z)
                    throw std::runtime_error("invalid solid");
                if (kind=="box") {
                    if (arena.cover.size()>=96) throw std::runtime_error("too many solids");
                    arena.cover.push_back({low,high,surface});
                } else {
                    if (!(row>>axis) || (axis!="+x" && axis!="-x" && axis!="+z" && axis!="-z") ||
                        arena.ramps.size()>=16)
                        throw std::runtime_error("invalid ramp");
                    arena.ramps.push_back({{low,high,surface},axis});
                }
            } else if (kind=="pickup") {
                int gear;
                if (!(row>>gear) || gear<0 || gear>5 || arena.pickups.size()>=16)
                    throw std::runtime_error("invalid pickup");
                arena.pickups.push_back({gear,read_point(row,64)});
            } else if (kind=="nav") {
                if (arena.nav.size()>=96) throw std::runtime_error("too many navigation markers");
                arena.nav.push_back(read_point(row,64));
            } else if (kind=="link") {
                int from,to;
                if (!(row>>from>>to) || from<0 || to<0 || from==to || edges.size()>=384)
                    throw std::runtime_error("invalid navigation link");
                edges.emplace_back(from,to);
            } else throw std::runtime_error("unknown marker");
            std::string extra;
            if (row>>extra) throw std::runtime_error("extra fields");
        } catch (const std::exception& error) {
            throw std::runtime_error(path.filename().string()+":"+std::to_string(lineNumber)+": "+error.what());
        }
    }
    if (!haveBounds || !havePad || homeMask!=3) throw std::runtime_error("required marker missing");
    arena.links.resize(arena.nav.size());
    for (auto [a,b]:edges) {
        if (static_cast<std::size_t>(std::max(a,b))>=arena.nav.size()) throw std::runtime_error("dangling link");
        if (std::find(arena.links[a].begin(),arena.links[a].end(),b)!=arena.links[a].end())
            throw std::runtime_error("duplicate link");
        arena.links[a].push_back(b);
        arena.links[b].push_back(a);
    }
    validate(arena);
    return arena;
}

Vec forward(int yaw, int pitch) {
    const float angle=yaw*pi/18000, elevation=pitch*pi/18000;
    return {std::sin(angle)*std::cos(elevation),std::sin(elevation),-std::cos(angle)*std::cos(elevation)};
}

float ray_box(Vec origin, Vec delta, const Box& box) {
    float enter=0, exit=1;
    const auto clip=[&](float at,float change,float low,float high) {
        if (std::abs(change)<1e-7f) return at>=low && at<=high;
        float a=(low-at)/change,b=(high-at)/change;
        if (a>b) std::swap(a,b);
        enter=std::max(enter,a);
        exit=std::min(exit,b);
        return enter<=exit;
    };
    if (!clip(origin.x,delta.x,box.low.x,box.high.x) ||
        !clip(origin.y,delta.y,box.low.y,box.high.y) ||
        !clip(origin.z,delta.z,box.low.z,box.high.z)) return 2;
    return enter;
}

float ray_solid(const Arena& arena, const std::vector<Box>& barriers, Vec origin, Vec delta) {
    float impact=2;
    for (const auto& box:arena.cover) impact=std::min(impact,ray_box(origin,delta,box));
    for (const auto& box:barriers) impact=std::min(impact,ray_box(origin,delta,box));
    for (const auto& ramp:arena.ramps) impact=std::min(impact,ray_ramp(origin,delta,ramp));
    if (origin.y+delta.y<0) impact=std::min(impact,-origin.y/delta.y);
    if (origin.x+delta.x>arena.width) impact=std::min(impact,(arena.width-origin.x)/delta.x);
    if (origin.x+delta.x< -arena.width) impact=std::min(impact,(-arena.width-origin.x)/delta.x);
    if (origin.z+delta.z>arena.depth) impact=std::min(impact,(arena.depth-origin.z)/delta.z);
    if (origin.z+delta.z< -arena.depth) impact=std::min(impact,(-arena.depth-origin.z)/delta.z);
    return impact;
}

float floor_height(const Arena& arena, Vec feet, float reach) {
    float best=0;
    for (const auto& box:arena.cover) {
        if (feet.x+radius>box.low.x && feet.x-radius<box.high.x &&
            feet.z+radius>box.low.z && feet.z-radius<box.high.z && box.high.y<=feet.y+reach)
            best=std::max(best,box.high.y);
    }
    for (const auto& ramp:arena.ramps) {
        const float height=ramp_top(ramp,feet);
        if (height<=feet.y+reach) best=std::max(best,height);
    }
    return best;
}

void move(const Arena& arena, const std::vector<Box>& barriers, Motion& motion, const Input& input) {
    const auto along=forward(input.yaw);
    const Vec right{-along.z,0,along.x};
    Vec wish=(right*float(input.across)+along*float(input.ahead))*.01f;
    if (wish.flat()>1) wish=wish.unit();
    const bool crouch=input.buttons&Crouch;
    if (motion.ground && crouch && !motion.crouchHeld && motion.velocity.flat()>6.4f) motion.slide=14;
    motion.crouchHeld=crouch;
    if (!crouch) motion.slide=0;
    float speed=crouch ? 3.8f : 8.f;
    if (motion.slide>0) {
        --motion.slide;
        speed=9.8f;
        if (wish.flat()<.05f) wish=Vec{motion.velocity.x,0,motion.velocity.z}.unit();
    }
    const float blend=motion.ground ? (motion.slide>0 ? .14f : .44f) : .09f;
    motion.velocity.x+=(wish.x*speed-motion.velocity.x)*blend;
    motion.velocity.z+=(wish.z*speed-motion.velocity.z)*blend;
    if (motion.ground && (input.buttons&Jump)) {
        motion.velocity.y=7.1f;
        motion.ground=false;
    }
    motion.velocity.y-=19.f*dt;
    const float height=crouch ? crouched : standing;
    const auto touching=[&](Vec point) {
        for (const auto& box:arena.cover) if (overlaps(point,height,box)) return true;
        for (const auto& box:barriers) if (overlaps(point,height,box)) return true;
        for (const auto& ramp:arena.ramps) {
            if (ramp_top(ramp,point)>point.y+.01f) return true;
        }
        return false;
    };
    // Subdivide displacement before testing axes so thin authored covers cannot be
    // skipped at the maximum speed. Only grounded movement can raise the feet.
    constexpr int sweeps=4;
    for (int step=0; step<sweeps; ++step) {
        for (int axis=0; axis<2; ++axis) {
            Vec candidate=motion.feet;
            if (axis==0) candidate.x=std::clamp(candidate.x+motion.velocity.x*dt/sweeps,
                                              -arena.width+radius,arena.width-radius);
            else candidate.z=std::clamp(candidate.z+motion.velocity.z*dt/sweeps,
                                        -arena.depth+radius,arena.depth-radius);
            if (motion.ground) {
                const float floor=floor_height(arena,candidate,.43f);
                if (std::abs(floor-candidate.y)<=.43f) candidate.y=floor;
            }
            if (!touching(candidate)) motion.feet=candidate;
            else if (axis==0) motion.velocity.x=0;
            else motion.velocity.z=0;
        }
        const float floor=floor_height(arena,motion.feet,.012f);
        Vec raised=motion.feet+Vec{0,motion.velocity.y*dt/sweeps,0};
        motion.ground=motion.velocity.y<=0 && raised.y<=floor;
        if (motion.ground) {
            motion.feet.y=floor;
            motion.velocity.y=0;
        } else if (!touching(raised)) motion.feet=raised;
        else motion.velocity.y=std::min(0.f,motion.velocity.y);
    }
    // Round at the state boundary so tiny platform-specific rounding errors do not
    // feed straight back into every following integration.
    for (float* part:{&motion.feet.x,&motion.feet.y,&motion.feet.z,
                     &motion.velocity.x,&motion.velocity.y,&motion.velocity.z})
        *part=std::round(*part*10000.f)*.0001f;
}

float distance_flat(Vec a, Vec b) { return (a-b).flat(); }
bool on_pad(Vec feet, const Arena& arena) {
    return std::abs(feet.y-arena.pad.y)<=1.35f && distance_flat(feet,arena.pad)<=arena.padRadius;
}
}
