#include "PhysicsWorld.h"

#include <float.h>
#include <math.h>
#include <string.h>

static const int kGBSubsteps = 2;
static const int kGBVelocityIterations = 10;
static const double kGBMaxDt = 1.0 / 30.0;
static const double kGBMaxLinearSpeed = 4800.0;
static const double kGBMaxAngularSpeed = 28.0;
static const double kGBDefaultLinearDamping = 0.04;
static const double kGBAngularDamping = 0.10;
static const double kGBSlop = 0.45;
static const double kGBBaumgarte = 0.18;
static const double kGBRestitutionThreshold = 45.0;
static const double kGBSleepLinearSpeedSq = 225.0;
static const double kGBSleepAngularSpeedSq = 0.04;
static const double kGBSleepDelaySec = 0.35;

typedef struct {
    double x;
    double y;
} GBVec2;

static inline double gb_clamp(double v, double lo, double hi) {
    if (!isfinite(v)) return lo;
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline GBVec2 gb_vec(double x, double y) {
    GBVec2 v = {x, y};
    return v;
}

static inline GBVec2 gb_add(GBVec2 a, GBVec2 b) {
    return gb_vec(a.x + b.x, a.y + b.y);
}

static inline GBVec2 gb_sub(GBVec2 a, GBVec2 b) {
    return gb_vec(a.x - b.x, a.y - b.y);
}

static inline GBVec2 gb_scale(GBVec2 a, double s) {
    return gb_vec(a.x * s, a.y * s);
}

static inline double gb_dot(GBVec2 a, GBVec2 b) {
    return a.x * b.x + a.y * b.y;
}

static inline double gb_cross(GBVec2 a, GBVec2 b) {
    return a.x * b.y - a.y * b.x;
}

static inline GBVec2 gb_rot(GBVec2 v, double c, double s) {
    return gb_vec(v.x * c - v.y * s, v.x * s + v.y * c);
}

static void gb_update_body_cache(GBBody *b) {
    b->cos_a = cos(b->angle);
    b->sin_a = sin(b->angle);
    double ex = fabs(b->cos_a) * b->half_w + fabs(b->sin_a) * b->half_h;
    double ey = fabs(b->sin_a) * b->half_w + fabs(b->cos_a) * b->half_h;
    b->aabb_min_x = b->x - ex;
    b->aabb_max_x = b->x + ex;
    b->aabb_min_y = b->y - ey;
    b->aabb_max_y = b->y + ey;
}

static void gb_body_corners(const GBBody *b, GBVec2 corners[4]) {
    GBVec2 ax = gb_vec(b->cos_a, b->sin_a);
    GBVec2 ay = gb_vec(-b->sin_a, b->cos_a);
    GBVec2 ex = gb_scale(ax, b->half_w);
    GBVec2 ey = gb_scale(ay, b->half_h);
    GBVec2 center = gb_vec(b->x, b->y);
    corners[0] = gb_sub(gb_sub(center, ex), ey);
    corners[1] = gb_sub(gb_add(center, ex), ey);
    corners[2] = gb_add(gb_add(center, ex), ey);
    corners[3] = gb_add(gb_sub(center, ex), ey);
}

static void gb_sanitize_body(GBBody *b, const GBWorldBounds *bounds) {
    if (!isfinite(b->x) || !isfinite(b->y)) {
        b->x = b->home_x;
        b->y = b->home_y;
        b->vx = 0.0;
        b->vy = 0.0;
    }
    if (!isfinite(b->vx) || !isfinite(b->vy)) {
        b->vx = 0.0;
        b->vy = 0.0;
    }
    if (!isfinite(b->angle) || !isfinite(b->omega)) {
        b->angle = 0.0;
        b->omega = 0.0;
    }
    b->vx = gb_clamp(b->vx, -kGBMaxLinearSpeed, kGBMaxLinearSpeed);
    b->vy = gb_clamp(b->vy, -kGBMaxLinearSpeed, kGBMaxLinearSpeed);
    b->omega = gb_clamp(b->omega, -kGBMaxAngularSpeed, kGBMaxAngularSpeed);

    while (b->angle > M_PI) b->angle -= 2.0 * M_PI;
    while (b->angle < -M_PI) b->angle += 2.0 * M_PI;

    double pad_x = bounds->max_x - bounds->min_x;
    double pad_y = bounds->max_y - bounds->min_y;
    if (pad_x > 0.0) {
        b->x = gb_clamp(b->x, bounds->min_x - pad_x, bounds->max_x + pad_x);
    }
    if (pad_y > 0.0) {
        b->y = gb_clamp(b->y, bounds->min_y - pad_y, bounds->max_y + pad_y);
    }
}

void gb_world_init(GBPhysicsWorld *world, GBWorldBounds bounds) {
    if (!world) return;
    memset(world, 0, sizeof(*world));
    if (bounds.max_x <= bounds.min_x) {
        bounds.min_x = 0.0;
        bounds.max_x = 390.0;
    }
    if (bounds.max_y <= bounds.min_y) {
        bounds.min_y = 0.0;
        bounds.max_y = 844.0;
    }
    world->bounds = bounds;
    world->gravity_x = 0.0;
    world->gravity_y = 2800.0;
    world->default_restitution = 0.50;
    world->default_friction = 0.30;
    world->linear_damping = kGBDefaultLinearDamping;
    world->allow_rotation = true;
    for (int i = 0; i < GB_MAX_GRABS; i++) {
        world->grabs[i].body_index = SIZE_MAX;
    }
}

void gb_world_clear(GBPhysicsWorld *world) {
    if (!world) return;
    GBWorldBounds bounds = world->bounds;
    double gx = world->gravity_x;
    double gy = world->gravity_y;
    double restitution = world->default_restitution;
    double friction = world->default_friction;
    double linear_damping = world->linear_damping;
    bool allow_rotation = world->allow_rotation;
    double corner_top = world->corner_radius_top;
    double corner_bottom = world->corner_radius_bottom;
    gb_world_init(world, bounds);
    world->gravity_x = gx;
    world->gravity_y = gy;
    world->default_restitution = restitution;
    world->default_friction = friction;
    world->linear_damping = linear_damping;
    world->allow_rotation = allow_rotation;
    world->corner_radius_top = corner_top;
    world->corner_radius_bottom = corner_bottom;
}

void gb_world_wake_all(GBPhysicsWorld *world) {
    if (!world) return;
    for (size_t i = 0; i < world->body_count; i++) {
        GBBody *b = &world->bodies[i];
        if (!b->active) continue;
        b->sleeping = false;
        b->sleep_timer = 0.0;
    }
}

void gb_world_set_material(GBPhysicsWorld *world,
                           double restitution,
                           double friction,
                           bool allow_rotation) {
    if (!world) return;
    world->default_restitution = gb_clamp(restitution, 0.0, 0.95);
    world->default_friction = gb_clamp(friction, 0.0, 1.0);
    world->allow_rotation = allow_rotation;
    for (size_t i = 0; i < world->body_count; i++) {
        GBBody *b = &world->bodies[i];
        if (!b->active) continue;
        b->restitution = world->default_restitution;
        b->friction = world->default_friction;
        b->sleeping = false;
        b->sleep_timer = 0.0;
        if (allow_rotation) {
            b->inv_inertia = (b->inertia > 0.0) ? (1.0 / b->inertia) : 0.0;
        } else {
            b->inv_inertia = 0.0;
            b->omega = 0.0;
        }
    }
}

void gb_world_set_damping(GBPhysicsWorld *world, double linear_damping) {
    if (!world) return;
    world->linear_damping = gb_clamp(linear_damping, 0.0, 2.0);
}

void gb_world_set_gravity(GBPhysicsWorld *world, double gx, double gy) {
    if (!world) return;
    double new_gx = isfinite(gx) ? gb_clamp(gx, -12000.0, 12000.0) : 0.0;
    double new_gy = isfinite(gy) ? gb_clamp(gy, -12000.0, 12000.0) : 2800.0;
    if (fabs(new_gx - world->gravity_x) + fabs(new_gy - world->gravity_y) > 45.0) {
        gb_world_wake_all(world);
    }
    world->gravity_x = new_gx;
    world->gravity_y = new_gy;
}

void gb_world_set_corner_radii(GBPhysicsWorld *world, double top_radius, double bottom_radius) {
    if (!world) return;
    double w = world->bounds.max_x - world->bounds.min_x;
    double h = world->bounds.max_y - world->bounds.min_y;
    double max_r = fmin(w, h) * 0.45;
    if (max_r < 0.0) max_r = 0.0;
    world->corner_radius_top = gb_clamp(top_radius, 0.0, max_r);
    world->corner_radius_bottom = gb_clamp(bottom_radius, 0.0, max_r);
    gb_world_wake_all(world);
}

static double gb_body_corner_radius(const GBBody *b) {
    double r = fmin(b->half_w, b->half_h) * 0.44;
    if (b->is_widget && r > 22.0) {
        r = 22.0;
    }
    return r;
}

size_t gb_world_add_body_with_pivot(GBPhysicsWorld *world,
                                    uintptr_t id,
                                    double x,
                                    double y,
                                    double pivot_ox,
                                    double pivot_oy,
                                    double half_w,
                                    double half_h,
                                    bool is_widget,
                                    bool is_dock) {
    if (!world || world->body_count >= GB_MAX_BODIES) return SIZE_MAX;
    if (!isfinite(x) || !isfinite(y) || !isfinite(pivot_ox) || !isfinite(pivot_oy) ||
        !isfinite(half_w) || !isfinite(half_h)) {
        return SIZE_MAX;
    }
    if (half_w <= 1.0 || half_h <= 1.0) return SIZE_MAX;

    size_t idx = world->body_count++;
    GBBody *b = &world->bodies[idx];
    memset(b, 0, sizeof(*b));
    b->id = id;
    b->home_x = x;
    b->home_y = y;
    b->pivot_ox = pivot_ox;
    b->pivot_oy = pivot_oy;
    b->x = x;
    b->y = y;
    b->half_w = half_w;
    b->half_h = half_h;

    double area = (2.0 * half_w) * (2.0 * half_h);
    double mass = pow(area / 3600.0, 0.65);
    if (mass < 0.42) mass = 0.42;
    if (mass > 4.5) mass = 4.5;
    double w = 2.0 * half_w;
    double h = 2.0 * half_h;
    double inertia = (mass * (w * w + h * h)) / 12.0;
    double min_side = (w < h) ? w : h;
    double smallness = gb_clamp((44.0 - min_side) / (44.0 - 16.0), 0.0, 1.0);

    b->mass = mass;
    b->inv_mass = 1.0 / mass;
    b->inertia = inertia;
    b->inv_inertia = world->allow_rotation ? (1.0 / inertia) : 0.0;
    b->restitution = world->default_restitution;
    b->friction = world->default_friction;
    b->gravity_scale = 1.0 - 0.58 * smallness;
    b->extra_damping = 1.35 * smallness;
    b->is_widget = is_widget;
    b->is_dock = is_dock;
    b->active = true;
    gb_update_body_cache(b);
    return idx;
}

size_t gb_world_add_body(GBPhysicsWorld *world,
                         uintptr_t id,
                         double x,
                         double y,
                         double half_w,
                         double half_h,
                         bool is_widget,
                         bool is_dock) {
    return gb_world_add_body_with_pivot(world, id, x, y, 0.0, 0.0,
                                        half_w, half_h, is_widget, is_dock);
}

void gb_body_view_translation(const GBBody *body, double *out_tx, double *out_ty) {
    if (!body || !out_tx || !out_ty) return;
    double c = body->cos_a;
    double s = body->sin_a;
    *out_tx = (body->x - body->home_x) + body->pivot_ox - (body->pivot_ox * c - body->pivot_oy * s);
    *out_ty = (body->y - body->home_y) + body->pivot_oy - (body->pivot_ox * s + body->pivot_oy * c);
}

bool gb_body_consume_render_pose(GBBody *body,
                                  double *out_tx,
                                  double *out_ty,
                                  double *out_cos,
                                  double *out_sin) {
    if (!body || !body->active) return false;
    double tx = 0.0, ty = 0.0;
    gb_body_view_translation(body, &tx, &ty);
    double angle = body->angle;
    if (body->render_initialized &&
        fabs(tx - body->last_render_tx) < 0.08 &&
        fabs(ty - body->last_render_ty) < 0.08 &&
        fabs(angle - body->last_render_angle) < 0.001) {
        return false;
    }
    body->render_initialized = true;
    body->last_render_tx = tx;
    body->last_render_ty = ty;
    body->last_render_angle = angle;
    if (out_tx) *out_tx = tx;
    if (out_ty) *out_ty = ty;
    if (out_cos) *out_cos = body->cos_a;
    if (out_sin) *out_sin = body->sin_a;
    return true;
}

void gb_world_apply_scatter_impulse(GBPhysicsWorld *world, double strength) {
    if (!world || !isfinite(strength) || strength <= 0.0) return;
    gb_world_wake_all(world);
    double cx = 0.5 * (world->bounds.min_x + world->bounds.max_x);
    double cy = 0.5 * (world->bounds.min_y + world->bounds.max_y);
    for (size_t i = 0; i < world->body_count; i++) {
        GBBody *b = &world->bodies[i];
        if (!b->active) continue;
        double dx = b->x - cx;
        double dy = b->y - cy;
        double len = sqrt(dx * dx + dy * dy);
        double nx = (len > 1e-3) ? (dx / len) : ((i % 2 == 0) ? 1.0 : -1.0);
        double ny = (len > 1e-3) ? (dy / len) : -0.5;
        double phase = (double)((i * 37) % 11) - 5.0;
        b->vx += nx * strength + phase * 10.0;
        b->vy += ny * strength - 32.0;
        if (world->allow_rotation) {
            b->omega += ((i % 2 == 0) ? 1.0 : -1.0) * (0.7 + 0.12 * fabs(phase));
        }
    }
}

void gb_world_apply_blast_at(GBPhysicsWorld *world, double x, double y, double strength) {
    if (!world || !isfinite(x) || !isfinite(y) || !isfinite(strength) || strength <= 0.0) return;
    gb_world_wake_all(world);
    for (size_t i = 0; i < world->body_count; i++) {
        GBBody *b = &world->bodies[i];
        if (!b->active) continue;
        double dx = b->x - x;
        double dy = b->y - y;
        double dist = sqrt(dx * dx + dy * dy);
        double nx = (dist > 1e-3) ? (dx / dist) : ((i % 2 == 0) ? 1.0 : -1.0);
        double ny = (dist > 1e-3) ? (dy / dist) : -1.0;
        double falloff = 120.0 / fmax(36.0, dist);
        double dv = gb_clamp(strength * falloff, 60.0, 2600.0);
        b->vx += nx * dv;
        b->vy += ny * dv - 80.0;
        if (world->allow_rotation) {
            b->omega += ((nx >= 0.0) ? 1.0 : -1.0) * fmin(10.0, dv * 0.008);
        }
        gb_sanitize_body(b, &world->bounds);
    }
}

void gb_world_nudge_body(GBPhysicsWorld *world,
                         size_t index,
                         double impulse_vx,
                         double impulse_vy,
                         double impulse_omega) {
    if (!world || index >= world->body_count) return;
    GBBody *b = &world->bodies[index];
    if (!b->active) return;
    gb_world_wake_all(world);
    if (isfinite(impulse_vx)) b->vx += impulse_vx;
    if (isfinite(impulse_vy)) b->vy += impulse_vy;
    if (world->allow_rotation && isfinite(impulse_omega)) b->omega += impulse_omega;
    gb_sanitize_body(b, &world->bounds);
}

size_t gb_world_hit_test(const GBPhysicsWorld *world, double x, double y) {
    if (!world || !isfinite(x) || !isfinite(y)) return SIZE_MAX;
    for (size_t idx = world->body_count; idx > 0; idx--) {
        size_t i = idx - 1;
        const GBBody *b = &world->bodies[i];
        if (!b->active) continue;
        double dx = x - b->x;
        double dy = y - b->y;
        double c = b->cos_a;
        double s = b->sin_a;
        double local_x = dx * c + dy * s;
        double local_y = -dx * s + dy * c;
        if (fabs(local_x) <= b->half_w + 5.0 && fabs(local_y) <= b->half_h + 5.0) {
            return i;
        }
    }
    // Second pass with a minimum 40x40pt touch target for small mini-app bodies.
    for (size_t idx = world->body_count; idx > 0; idx--) {
        size_t i = idx - 1;
        const GBBody *b = &world->bodies[i];
        if (!b->active || (b->half_w >= 16.0 && b->half_h >= 16.0)) continue;
        double dx = x - b->x;
        double dy = y - b->y;
        double c = b->cos_a;
        double s = b->sin_a;
        double local_x = dx * c + dy * s;
        double local_y = -dx * s + dy * c;
        double pad_w = fmax(b->half_w + 5.0, 20.0);
        double pad_h = fmax(b->half_h + 5.0, 20.0);
        if (fabs(local_x) <= pad_w && fabs(local_y) <= pad_h) {
            return i;
        }
    }
    return SIZE_MAX;
}

static int gb_find_grab_slot(const GBPhysicsWorld *world, uintptr_t touch_id) {
    for (int i = 0; i < GB_MAX_GRABS; i++) {
        if (world->grabs[i].active && world->grabs[i].touch_id == touch_id) {
            return i;
        }
    }
    return -1;
}

bool gb_world_begin_grab_touch(GBPhysicsWorld *world,
                               uintptr_t touch_id,
                               size_t body_index,
                               double pointer_x,
                               double pointer_y) {
    if (!world || body_index >= world->body_count) return false;
    if (!isfinite(pointer_x) || !isfinite(pointer_y)) return false;
    GBBody *b = &world->bodies[body_index];
    if (!b->active) return false;

    int existing = gb_find_grab_slot(world, touch_id);
    if (existing >= 0) {
        gb_world_end_grab_touch(world, touch_id);
    }

    int slot_idx = -1;
    for (int i = 0; i < GB_MAX_GRABS; i++) {
        if (!world->grabs[i].active) {
            slot_idx = i;
            break;
        }
    }
    if (slot_idx < 0) return false;

    gb_world_wake_all(world);

    double dx = pointer_x - b->x;
    double dy = pointer_y - b->y;
    double c = b->cos_a;
    double s = b->sin_a;
    GBGrabSlot *slot = &world->grabs[slot_idx];
    slot->active = true;
    slot->touch_id = touch_id;
    slot->body_index = body_index;
    slot->local_x = gb_clamp(dx * c + dy * s, -b->half_w, b->half_w);
    slot->local_y = gb_clamp(-dx * s + dy * c, -b->half_h, b->half_h);
    slot->target_x = pointer_x;
    slot->target_y = pointer_y;
    slot->release_vx = 0.0;
    slot->release_vy = 0.0;
    slot->last_move_age = 0.0;
    b->grab_count += 1;
    return true;
}

void gb_world_move_grab_touch(GBPhysicsWorld *world,
                              uintptr_t touch_id,
                              double pointer_x,
                              double pointer_y,
                              double dt_sec) {
    if (!world || !isfinite(pointer_x) || !isfinite(pointer_y)) return;
    int idx = gb_find_grab_slot(world, touch_id);
    if (idx < 0) return;

    GBGrabSlot *slot = &world->grabs[idx];
    if (slot->body_index < world->body_count) {
        world->bodies[slot->body_index].sleeping = false;
        world->bodies[slot->body_index].sleep_timer = 0.0;
    }
    double prev_x = slot->target_x;
    double prev_y = slot->target_y;
    slot->target_x = pointer_x;
    slot->target_y = pointer_y;
    if (isfinite(dt_sec) && dt_sec > 1e-4) {
        double step_dist = hypot(pointer_x - prev_x, pointer_y - prev_y);
        if (step_dist >= 1.5 || slot->last_move_age > 0.04) {
            double inst_vx = (pointer_x - prev_x) / dt_sec;
            double inst_vy = (pointer_y - prev_y) / dt_sec;
            inst_vx = gb_clamp(inst_vx, -kGBMaxLinearSpeed, kGBMaxLinearSpeed);
            inst_vy = gb_clamp(inst_vy, -kGBMaxLinearSpeed, kGBMaxLinearSpeed);
            slot->release_vx = 0.45 * slot->release_vx + 0.55 * inst_vx;
            slot->release_vy = 0.45 * slot->release_vy + 0.55 * inst_vy;
        }
    }
    slot->last_move_age = 0.0;
}

void gb_world_end_grab_touch(GBPhysicsWorld *world, uintptr_t touch_id) {
    if (!world) return;
    int idx = gb_find_grab_slot(world, touch_id);
    if (idx < 0) return;

    GBGrabSlot *slot = &world->grabs[idx];
    if (slot->body_index < world->body_count) {
        GBBody *b = &world->bodies[slot->body_index];
        if (b->grab_count > 0) b->grab_count -= 1;
        if (b->grab_count == 0) {
            double blend_vx = 0.25 * b->vx + 0.90 * slot->release_vx;
            double blend_vy = 0.25 * b->vy + 0.90 * slot->release_vy;
            b->vx = gb_clamp(blend_vx, -kGBMaxLinearSpeed, kGBMaxLinearSpeed);
            b->vy = gb_clamp(blend_vy, -kGBMaxLinearSpeed, kGBMaxLinearSpeed);
        }
    }
    gb_world_wake_all(world);
    slot->active = false;
    slot->touch_id = 0;
    slot->body_index = SIZE_MAX;
}

void gb_world_clear_grabs(GBPhysicsWorld *world) {
    if (!world) return;
    for (int i = 0; i < GB_MAX_GRABS; i++) {
        if (world->grabs[i].active) {
            gb_world_end_grab_touch(world, world->grabs[i].touch_id);
        }
    }
}

void gb_world_set_field_touch(GBPhysicsWorld *world,
                              uintptr_t touch_id,
                              bool active,
                              double x,
                              double y,
                              double strength,
                              double min_radius) {
    if (!world) return;
    int idx = -1;
    int empty = -1;
    for (int i = 0; i < GB_MAX_FIELDS; i++) {
        if (world->fields[i].active && world->fields[i].touch_id == touch_id) {
            idx = i;
            break;
        }
        if (!world->fields[i].active && empty < 0) {
            empty = i;
        }
    }
    if (!active || !isfinite(x) || !isfinite(y)) {
        if (idx >= 0) {
            world->fields[idx].active = false;
            world->fields[idx].touch_id = 0;
        }
        return;
    }
    int target = (idx >= 0) ? idx : empty;
    if (target < 0) return;

    gb_world_wake_all(world);
    world->fields[target].active = true;
    world->fields[target].touch_id = touch_id;
    world->fields[target].x = x;
    world->fields[target].y = y;
    world->fields[target].strength = isfinite(strength) ? gb_clamp(strength, -24000.0, 24000.0) : 5000.0;
    world->fields[target].min_radius = isfinite(min_radius) ? gb_clamp(min_radius, 16.0, 300.0) : 44.0;
}

void gb_world_clear_fields(GBPhysicsWorld *world) {
    if (!world) return;
    for (int i = 0; i < GB_MAX_FIELDS; i++) {
        world->fields[i].active = false;
        world->fields[i].touch_id = 0;
    }
}

bool gb_world_begin_grab(GBPhysicsWorld *world, size_t body_index, double pointer_x, double pointer_y) {
    return gb_world_begin_grab_touch(world, (uintptr_t)1, body_index, pointer_x, pointer_y);
}

void gb_world_move_grab(GBPhysicsWorld *world, double pointer_x, double pointer_y, double dt_sec) {
    gb_world_move_grab_touch(world, (uintptr_t)1, pointer_x, pointer_y, dt_sec);
}

void gb_world_end_grab(GBPhysicsWorld *world) {
    gb_world_end_grab_touch(world, (uintptr_t)1);
}

void gb_world_set_finger_field(GBPhysicsWorld *world,
                               bool active,
                               double x,
                               double y,
                               double strength,
                               double min_radius) {
    gb_world_set_field_touch(world, (uintptr_t)1, active, x, y, strength, min_radius);
}

static int gb_clip_segment_against_line(GBVec2 v_in[2], GBVec2 normal, double offset, GBVec2 v_out[2]) {
    int count = 0;
    double d0 = gb_dot(normal, v_in[0]) - offset;
    double d1 = gb_dot(normal, v_in[1]) - offset;
    if (d0 <= 0.0) v_out[count++] = v_in[0];
    if (d1 <= 0.0) v_out[count++] = v_in[1];
    if (d0 * d1 < 0.0) {
        double alpha = d0 / (d0 - d1);
        v_out[count++] = gb_add(v_in[0], gb_scale(gb_sub(v_in[1], v_in[0]), alpha));
    }
    return count;
}

static void gb_incident_edge(const GBBody *inc, GBVec2 normal_into_inc, GBVec2 edge[2]) {
    GBVec2 ax = gb_vec(inc->cos_a, inc->sin_a);
    GBVec2 ay = gb_vec(-inc->sin_a, inc->cos_a);
    double dx = gb_dot(normal_into_inc, ax);
    double dy = gb_dot(normal_into_inc, ay);
    GBVec2 c = gb_vec(inc->x, inc->y);

    if (fabs(dx) > fabs(dy)) {
        double sign = (dx > 0.0) ? 1.0 : -1.0;
        GBVec2 face_center = gb_add(c, gb_scale(ax, sign * inc->half_w));
        GBVec2 span = gb_scale(ay, inc->half_h);
        edge[0] = gb_sub(face_center, span);
        edge[1] = gb_add(face_center, span);
    } else {
        double sign = (dy > 0.0) ? 1.0 : -1.0;
        GBVec2 face_center = gb_add(c, gb_scale(ay, sign * inc->half_h));
        GBVec2 span = gb_scale(ax, inc->half_w);
        edge[0] = gb_sub(face_center, span);
        edge[1] = gb_add(face_center, span);
    }
}

static void gb_push_contact(GBPhysicsWorld *world,
                            int *contact_count,
                            int idx_a,
                            int idx_b,
                            GBVec2 point,
                            GBVec2 normal_a_to_b,
                            double penetration,
                            double sub_dt,
                            double *max_impact) {
    if (*contact_count >= GB_MAX_CONTACTS || penetration <= 0.0) return;

    GBBody *a = &world->bodies[idx_a];
    GBBody *b = (idx_b >= 0) ? &world->bodies[idx_b] : NULL;

    double rax = point.x - a->x;
    double ray = point.y - a->y;
    double rbx = b ? (point.x - b->x) : 0.0;
    double rby = b ? (point.y - b->y) : 0.0;

    double vax = a->vx - a->omega * ray;
    double vay = a->vy + a->omega * rax;
    double vbx = b ? (b->vx - b->omega * rby) : 0.0;
    double vby = b ? (b->vy + b->omega * rbx) : 0.0;

    double rvx = vbx - vax;
    double rvy = vby - vay;
    double vn0 = rvx * normal_a_to_b.x + rvy * normal_a_to_b.y;

    if (b && (a->sleeping != b->sleeping) &&
        (fabs(vn0) > 18.0 || penetration > kGBSlop * 2.0)) {
        a->sleeping = false;
        a->sleep_timer = 0.0;
        b->sleeping = false;
        b->sleep_timer = 0.0;
    }

    double inv_mass_sum = a->inv_mass + (b ? b->inv_mass : 0.0);
    double ra_cn = rax * normal_a_to_b.y - ray * normal_a_to_b.x;
    double rb_cn = b ? (rbx * normal_a_to_b.y - rby * normal_a_to_b.x) : 0.0;
    double denom_n = inv_mass_sum +
                     ra_cn * ra_cn * a->inv_inertia +
                     (b ? rb_cn * rb_cn * b->inv_inertia : 0.0);
    if (denom_n <= 1e-9) return;

    double tx = -normal_a_to_b.y;
    double ty = normal_a_to_b.x;
    double ra_ct = rax * ty - ray * tx;
    double rb_ct = b ? (rbx * ty - rby * tx) : 0.0;
    double denom_t = inv_mass_sum +
                     ra_ct * ra_ct * a->inv_inertia +
                     (b ? rb_ct * rb_ct * b->inv_inertia : 0.0);

    double restitution = b ? fmin(a->restitution, b->restitution) : a->restitution;
    double friction = b ? sqrt(a->friction * b->friction) : a->friction;

    double bounce = (vn0 < -kGBRestitutionThreshold) ? (-restitution * vn0) : 0.0;
    double baume = (penetration > kGBSlop && sub_dt > 1e-6)
        ? ((kGBBaumgarte / sub_dt) * (penetration - kGBSlop))
        : 0.0;
    if (baume > 260.0) baume = 260.0;

    if (-vn0 > *max_impact) *max_impact = -vn0;

    GBContact *c = &world->contacts[(*contact_count)++];
    c->a = idx_a;
    c->b = idx_b;
    c->rax = rax;
    c->ray = ray;
    c->rbx = rbx;
    c->rby = rby;
    c->nx = normal_a_to_b.x;
    c->ny = normal_a_to_b.y;
    c->tx = tx;
    c->ty = ty;
    c->mass_n = 1.0 / denom_n;
    c->mass_t = (denom_t > 1e-9) ? (1.0 / denom_t) : 0.0;
    c->bias = (bounce > baume) ? bounce : baume;
    c->friction = friction;
    c->jn_acc = 0.0;
    c->jt_acc = 0.0;
}

static void gb_detect_wall_contacts(GBPhysicsWorld *world,
                                    int idx,
                                    int *contact_count,
                                    double sub_dt,
                                    double *max_impact) {
    const GBBody *b = &world->bodies[idx];
    const GBWorldBounds *bounds = &world->bounds;
    double corner_margin = (world->corner_radius_top > world->corner_radius_bottom)
        ? world->corner_radius_top : world->corner_radius_bottom;
    bool clear_x = (b->aabb_min_x >= bounds->min_x + corner_margin &&
                    b->aabb_max_x <= bounds->max_x - corner_margin);
    bool clear_y = (b->aabb_min_y >= bounds->min_y + world->corner_radius_top &&
                    b->aabb_max_y <= bounds->max_y - world->corner_radius_bottom);
    if ((b->aabb_min_x >= bounds->min_x && b->aabb_max_x <= bounds->max_x &&
         b->aabb_min_y >= bounds->min_y && b->aabb_max_y <= bounds->max_y) &&
        (clear_x || clear_y)) {
        return;
    }

    GBVec2 corners[4];
    gb_body_corners(b, corners);

    for (int k = 0; k < 4; k++) {
        double pen_left = bounds->min_x - corners[k].x;
        double pen_right = corners[k].x - bounds->max_x;
        double pen_top = bounds->min_y - corners[k].y;
        double pen_bottom = corners[k].y - bounds->max_y;

        if (pen_left > 0.0) {
            gb_push_contact(world, contact_count, idx, -1, corners[k],
                            gb_vec(-1.0, 0.0), pen_left, sub_dt, max_impact);
        }
        if (pen_right > 0.0) {
            gb_push_contact(world, contact_count, idx, -1, corners[k],
                            gb_vec(1.0, 0.0), pen_right, sub_dt, max_impact);
        }
        if (pen_top > 0.0) {
            gb_push_contact(world, contact_count, idx, -1, corners[k],
                            gb_vec(0.0, -1.0), pen_top, sub_dt, max_impact);
        }
        if (pen_bottom > 0.0) {
            gb_push_contact(world, contact_count, idx, -1, corners[k],
                            gb_vec(0.0, 1.0), pen_bottom, sub_dt, max_impact);
        }
    }

    if (world->corner_radius_bottom > 0.0 || world->corner_radius_top > 0.0) {
        double r_body = gb_body_corner_radius(b);
        double inset_w = fmax(0.0, b->half_w - r_body);
        double inset_h = fmax(0.0, b->half_h - r_body);
        static const double kSX[4] = {-1.0, 1.0, 1.0, -1.0};
        static const double kSY[4] = {-1.0, -1.0, 1.0, 1.0};
        double r_bot = world->corner_radius_bottom;
        double r_top = world->corner_radius_top;

        for (int k = 0; k < 4; k++) {
            GBVec2 q = gb_add(gb_vec(b->x, b->y),
                              gb_rot(gb_vec(kSX[k] * inset_w, kSY[k] * inset_h),
                                     b->cos_a, b->sin_a));
            double R = 0.0, cx = 0.0, cy = 0.0;
            if (r_bot > r_body && q.x < bounds->min_x + r_bot && q.y > bounds->max_y - r_bot) {
                R = r_bot;
                cx = bounds->min_x + r_bot;
                cy = bounds->max_y - r_bot;
            } else if (r_bot > r_body && q.x > bounds->max_x - r_bot && q.y > bounds->max_y - r_bot) {
                R = r_bot;
                cx = bounds->max_x - r_bot;
                cy = bounds->max_y - r_bot;
            } else if (r_top > r_body && q.x < bounds->min_x + r_top && q.y < bounds->min_y + r_top) {
                R = r_top;
                cx = bounds->min_x + r_top;
                cy = bounds->min_y + r_top;
            } else if (r_top > r_body && q.x > bounds->max_x - r_top && q.y < bounds->min_y + r_top) {
                R = r_top;
                cx = bounds->max_x - r_top;
                cy = bounds->min_y + r_top;
            }
            if (R > r_body) {
                double dx = q.x - cx;
                double dy = q.y - cy;
                double dist = hypot(dx, dy);
                double limit = R - r_body;
                if (dist > limit && dist > 1e-6) {
                    double nx = dx / dist;
                    double ny = dy / dist;
                    GBVec2 contact_pt = gb_vec(q.x + nx * r_body, q.y + ny * r_body);
                    gb_push_contact(world, contact_count, idx, -1, contact_pt,
                                    gb_vec(nx, ny), dist - limit, sub_dt, max_impact);
                }
            }
        }
    }
}

static void gb_detect_obb_pair(GBPhysicsWorld *world,
                               int idx_a,
                               int idx_b,
                               int *contact_count,
                               double sub_dt,
                               double *max_impact) {
    const GBBody *a = &world->bodies[idx_a];
    const GBBody *b = &world->bodies[idx_b];

    if (a->aabb_max_x < b->aabb_min_x || b->aabb_max_x < a->aabb_min_x ||
        a->aabb_max_y < b->aabb_min_y || b->aabb_max_y < a->aabb_min_y) {
        return;
    }

    GBVec2 a_axes[2] = {gb_vec(a->cos_a, a->sin_a), gb_vec(-a->sin_a, a->cos_a)};
    GBVec2 b_axes[2] = {gb_vec(b->cos_a, b->sin_a), gb_vec(-b->sin_a, b->cos_a)};
    GBVec2 axes[4] = {a_axes[0], a_axes[1], b_axes[0], b_axes[1]};
    double a_ext[2] = {a->half_w, a->half_h};
    double b_ext[2] = {b->half_w, b->half_h};

    double min_overlap = DBL_MAX;
    int best_axis = -1;
    GBVec2 best_normal = gb_vec(1.0, 0.0);
    GBVec2 delta = gb_vec(b->x - a->x, b->y - a->y);

    for (int i = 0; i < 4; i++) {
        GBVec2 axis = axes[i];
        double ra = a_ext[0] * fabs(gb_dot(a_axes[0], axis)) +
                    a_ext[1] * fabs(gb_dot(a_axes[1], axis));
        double rb = b_ext[0] * fabs(gb_dot(b_axes[0], axis)) +
                    b_ext[1] * fabs(gb_dot(b_axes[1], axis));
        double dist = fabs(gb_dot(delta, axis));
        double overlap = (ra + rb) - dist;
        if (overlap <= 0.0) return;
        if (overlap < min_overlap) {
            min_overlap = overlap;
            best_axis = i;
            best_normal = (gb_dot(delta, axis) >= 0.0) ? axis : gb_scale(axis, -1.0);
        }
    }

    if (best_axis < 0) return;

    const GBBody *ref = (best_axis < 2) ? a : b;
    const GBBody *inc = (best_axis < 2) ? b : a;
    GBVec2 ref_normal = (best_axis < 2) ? best_normal : gb_scale(best_normal, -1.0);

    GBVec2 ref_ax = gb_vec(ref->cos_a, ref->sin_a);
    GBVec2 ref_ay = gb_vec(-ref->sin_a, ref->cos_a);
    int ref_axis_idx = (best_axis % 2);
    GBVec2 ref_tangent = (ref_axis_idx == 0) ? ref_ay : ref_ax;
    double ref_half_n = (ref_axis_idx == 0) ? ref->half_w : ref->half_h;
    double ref_half_t = (ref_axis_idx == 0) ? ref->half_h : ref->half_w;

    GBVec2 ref_center = gb_vec(ref->x, ref->y);
    double front_offset = gb_dot(ref_center, ref_normal) + ref_half_n;
    double side_center = gb_dot(ref_center, ref_tangent);

    GBVec2 inc_edge[2];
    gb_incident_edge(inc, gb_scale(ref_normal, -1.0), inc_edge);

    GBVec2 clip1[2], clip2[2];
    int c1 = gb_clip_segment_against_line(inc_edge, ref_tangent, side_center + ref_half_t, clip1);
    if (c1 < 2) return;
    int c2 = gb_clip_segment_against_line(clip1, gb_scale(ref_tangent, -1.0),
                                          -(side_center - ref_half_t), clip2);
    if (c2 < 1) return;

    int pushed = 0;
    for (int k = 0; k < c2; k++) {
        double sep = gb_dot(clip2[k], ref_normal) - front_offset;
        if (sep <= 0.0) {
            gb_push_contact(world, contact_count, idx_a, idx_b, clip2[k],
                            best_normal, -sep, sub_dt, max_impact);
            pushed++;
        }
    }
    if (pushed == 0) {
        GBVec2 mid = gb_add(gb_vec(a->x, a->y), gb_scale(best_normal, 0.5 * gb_dot(delta, best_normal)));
        gb_push_contact(world, contact_count, idx_a, idx_b, mid,
                        best_normal, min_overlap, sub_dt, max_impact);
    }
}

GBStepResult gb_world_step(GBPhysicsWorld *world, double dt_sec) {
    GBStepResult result = {0.0, false};
    if (!world || !isfinite(dt_sec) || dt_sec <= 0.0) return result;

    bool any_field_active = false;
    for (int f = 0; f < GB_MAX_FIELDS; f++) {
        if (world->fields[f].active) {
            any_field_active = true;
            break;
        }
    }
    bool any_grab_active = false;
    for (int g = 0; g < GB_MAX_GRABS; g++) {
        if (world->grabs[g].active) {
            any_grab_active = true;
            break;
        }
    }

    bool any_awake = any_field_active || any_grab_active;
    if (!any_awake) {
        for (size_t i = 0; i < world->body_count; i++) {
            if (world->bodies[i].active && !world->bodies[i].sleeping) {
                any_awake = true;
                break;
            }
        }
    }
    if (!any_awake) {
        return result;
    }

    double total_dt = gb_clamp(dt_sec, 0.0, kGBMaxDt);
    double sub_dt = total_dt / (double)kGBSubsteps;
    double lin_damp = exp(-world->linear_damping * sub_dt);
    double ang_damp = exp(-kGBAngularDamping * sub_dt);

    int sorted[GB_MAX_BODIES];

    for (int step = 0; step < kGBSubsteps; step++) {
        // 1. Update trig + AABB cache and sweep-and-prune sorted index list
        size_t active_n = 0;
        for (size_t i = 0; i < world->body_count; i++) {
            GBBody *b = &world->bodies[i];
            if (!b->active) continue;
            if (!b->sleeping) {
                gb_update_body_cache(b);
            }
            sorted[active_n++] = (int)i;
        }
        for (size_t i = 1; i < active_n; i++) {
            int key = sorted[i];
            double key_x = world->bodies[key].aabb_min_x;
            size_t j = i;
            while (j > 0 && world->bodies[sorted[j - 1]].aabb_min_x > key_x) {
                sorted[j] = sorted[j - 1];
                j--;
            }
            sorted[j] = key;
        }

        // 2. Apply external forces (gravity, fields, grabs, damping)
        for (size_t i = 0; i < world->body_count; i++) {
            GBBody *b = &world->bodies[i];
            if (!b->active || b->sleeping) continue;

            if (b->grab_count == 0) {
                b->vx += world->gravity_x * b->gravity_scale * sub_dt;
                b->vy += world->gravity_y * b->gravity_scale * sub_dt;

                if (any_field_active) {
                    for (int f = 0; f < GB_MAX_FIELDS; f++) {
                        const GBFieldSlot *slot = &world->fields[f];
                        if (!slot->active) continue;
                        double fx = slot->x - b->x;
                        double fy = slot->y - b->y;
                        double dist = sqrt(fx * fx + fy * fy);
                        if (dist > 1e-3) {
                            double clamped_r = (dist < slot->min_radius) ? slot->min_radius : dist;
                            double accel = (slot->strength * 145.0) / (clamped_r + 22.0) +
                                           (slot->strength * 3500.0) / (clamped_r * clamped_r);
                            accel = gb_clamp(accel, -11000.0, 11000.0);
                            b->vx += (fx / dist) * accel * sub_dt;
                            b->vy += (fy / dist) * accel * sub_dt;
                        }
                    }
                }

                if (b->extra_damping > 0.0) {
                    double b_lin = exp(-(world->linear_damping + b->extra_damping) * sub_dt);
                    double b_ang = exp(-(kGBAngularDamping + b->extra_damping * 1.05) * sub_dt);
                    b->vx *= b_lin;
                    b->vy *= b_lin;
                    b->omega *= b_ang;
                } else {
                    b->vx *= lin_damp;
                    b->vy *= lin_damp;
                    b->omega *= ang_damp;
                }
            }
        }

        if (any_grab_active) {
            for (int g = 0; g < GB_MAX_GRABS; g++) {
                GBGrabSlot *slot = &world->grabs[g];
                if (!slot->active || slot->body_index >= world->body_count) continue;
                GBBody *b = &world->bodies[slot->body_index];
                if (!b->active) continue;
                b->sleeping = false;
                b->sleep_timer = 0.0;

                slot->last_move_age += sub_dt;
                if (slot->last_move_age > 0.06) {
                    double hold_decay = exp(-18.0 * sub_dt);
                    slot->release_vx *= hold_decay;
                    slot->release_vy *= hold_decay;
                }

                GBVec2 r = gb_rot(gb_vec(slot->local_x, slot->local_y), b->cos_a, b->sin_a);
                GBVec2 world_anchor = gb_add(gb_vec(b->x, b->y), r);
                GBVec2 err = gb_sub(gb_vec(slot->target_x, slot->target_y), world_anchor);
                GBVec2 point_vel = gb_vec(b->vx - b->omega * r.y, b->vy + b->omega * r.x);

                const double kp = 1150.0;
                const double kd = 46.0;
                GBVec2 force = gb_sub(gb_scale(err, kp * b->mass), gb_scale(point_vel, kd * b->mass));
                GBVec2 impulse = gb_scale(force, sub_dt);
                b->vx += impulse.x * b->inv_mass;
                b->vy += impulse.y * b->inv_mass;
                b->omega += gb_cross(r, impulse) * b->inv_inertia;
                b->vx *= exp(-2.0 * sub_dt);
                b->vy *= exp(-2.0 * sub_dt);
                b->omega *= exp(-3.5 * sub_dt);
            }
        }

        for (size_t i = 0; i < world->body_count; i++) {
            GBBody *b = &world->bodies[i];
            if (!b->active || b->sleeping) continue;
            if (!world->allow_rotation) {
                b->omega = 0.0;
                b->angle *= exp(-12.0 * sub_dt);
                if (fabs(b->angle) < 1e-4) b->angle = 0.0;
            }
            gb_sanitize_body(b, &world->bounds);
        }

        // 3. Sweep-and-prune contact manifold detection
        int contact_count = 0;
        for (size_t si = 0; si < active_n; si++) {
            int idx_a = sorted[si];
            const GBBody *a = &world->bodies[idx_a];
            if (!a->sleeping) {
                gb_detect_wall_contacts(world, idx_a, &contact_count, sub_dt, &result.max_impact_speed);
            }
            for (size_t sj = si + 1; sj < active_n; sj++) {
                int idx_b = sorted[sj];
                const GBBody *b = &world->bodies[idx_b];
                if (b->aabb_min_x > a->aabb_max_x) break;
                if (a->sleeping && b->sleeping) continue;
                gb_detect_obb_pair(world, idx_a, idx_b, &contact_count, sub_dt, &result.max_impact_speed);
            }
        }

        // 4. Sequential-impulse solver with accumulated clamping
        for (int iter = 0; iter < kGBVelocityIterations; iter++) {
            for (int c_idx = 0; c_idx < contact_count; c_idx++) {
                GBContact *c = &world->contacts[c_idx];
                GBBody *a = &world->bodies[c->a];
                GBBody *b = (c->b >= 0) ? &world->bodies[c->b] : NULL;

                double vax = a->vx - a->omega * c->ray;
                double vay = a->vy + a->omega * c->rax;
                double vbx = b ? (b->vx - b->omega * c->rby) : 0.0;
                double vby = b ? (b->vy + b->omega * c->rbx) : 0.0;

                double rvx = vbx - vax;
                double rvy = vby - vay;
                double vn = rvx * c->nx + rvy * c->ny;

                double djn = (-vn + c->bias) * c->mass_n;
                double new_jn = c->jn_acc + djn;
                if (new_jn < 0.0) new_jn = 0.0;
                double delta_jn = new_jn - c->jn_acc;
                c->jn_acc = new_jn;

                double pnx = c->nx * delta_jn;
                double pny = c->ny * delta_jn;
                a->vx -= pnx * a->inv_mass;
                a->vy -= pny * a->inv_mass;
                a->omega -= (c->rax * pny - c->ray * pnx) * a->inv_inertia;
                if (b) {
                    b->vx += pnx * b->inv_mass;
                    b->vy += pny * b->inv_mass;
                    b->omega += (c->rbx * pny - c->rby * pnx) * b->inv_inertia;
                }

                vax = a->vx - a->omega * c->ray;
                vay = a->vy + a->omega * c->rax;
                vbx = b ? (b->vx - b->omega * c->rby) : 0.0;
                vby = b ? (b->vy + b->omega * c->rbx) : 0.0;
                rvx = vbx - vax;
                rvy = vby - vay;
                double vt = rvx * c->tx + rvy * c->ty;

                double djt = -vt * c->mass_t;
                double max_jt = c->friction * c->jn_acc;
                double new_jt = gb_clamp(c->jt_acc + djt, -max_jt, max_jt);
                double delta_jt = new_jt - c->jt_acc;
                c->jt_acc = new_jt;

                double ptx = c->tx * delta_jt;
                double pty = c->ty * delta_jt;
                a->vx -= ptx * a->inv_mass;
                a->vy -= pty * a->inv_mass;
                a->omega -= (c->rax * pty - c->ray * ptx) * a->inv_inertia;
                if (b) {
                    b->vx += ptx * b->inv_mass;
                    b->vy += pty * b->inv_mass;
                    b->omega += (c->rbx * pty - c->rby * ptx) * b->inv_inertia;
                }
            }
        }

        // 5. Integrate positions + sleep check
        for (size_t i = 0; i < world->body_count; i++) {
            GBBody *b = &world->bodies[i];
            if (!b->active || b->sleeping) continue;

            b->x += b->vx * sub_dt;
            b->y += b->vy * sub_dt;
            if (world->allow_rotation) {
                b->angle += b->omega * sub_dt;
            }
            gb_update_body_cache(b);

            double hard_slop = kGBSlop * 2.0;
            if (b->aabb_min_x < world->bounds.min_x - hard_slop) {
                b->x += (world->bounds.min_x - hard_slop - b->aabb_min_x) * 0.5;
            } else if (b->aabb_max_x > world->bounds.max_x + hard_slop) {
                b->x -= (b->aabb_max_x - (world->bounds.max_x + hard_slop)) * 0.5;
            }
            if (b->aabb_min_y < world->bounds.min_y - hard_slop) {
                b->y += (world->bounds.min_y - hard_slop - b->aabb_min_y) * 0.5;
            } else if (b->aabb_max_y > world->bounds.max_y + hard_slop) {
                b->y -= (b->aabb_max_y - (world->bounds.max_y + hard_slop)) * 0.5;
            }

            if (world->corner_radius_bottom > 0.0 || world->corner_radius_top > 0.0) {
                double r_body = gb_body_corner_radius(b);
                double inset_w = fmax(0.0, b->half_w - r_body);
                double inset_h = fmax(0.0, b->half_h - r_body);
                static const double kSX[4] = {-1.0, 1.0, 1.0, -1.0};
                static const double kSY[4] = {-1.0, -1.0, 1.0, 1.0};
                double r_bot = world->corner_radius_bottom;
                double r_top = world->corner_radius_top;
                const GBWorldBounds *bnds = &world->bounds;
                for (int k = 0; k < 4; k++) {
                    GBVec2 q = gb_add(gb_vec(b->x, b->y),
                                      gb_rot(gb_vec(kSX[k] * inset_w, kSY[k] * inset_h),
                                             b->cos_a, b->sin_a));
                    double R = 0.0, cx = 0.0, cy = 0.0;
                    if (r_bot > r_body && q.x < bnds->min_x + r_bot && q.y > bnds->max_y - r_bot) {
                        R = r_bot;
                        cx = bnds->min_x + r_bot;
                        cy = bnds->max_y - r_bot;
                    } else if (r_bot > r_body && q.x > bnds->max_x - r_bot && q.y > bnds->max_y - r_bot) {
                        R = r_bot;
                        cx = bnds->max_x - r_bot;
                        cy = bnds->max_y - r_bot;
                    } else if (r_top > r_body && q.x < bnds->min_x + r_top && q.y < bnds->min_y + r_top) {
                        R = r_top;
                        cx = bnds->min_x + r_top;
                        cy = bnds->min_y + r_top;
                    } else if (r_top > r_body && q.x > bnds->max_x - r_top && q.y < bnds->min_y + r_top) {
                        R = r_top;
                        cx = bnds->max_x - r_top;
                        cy = bnds->min_y + r_top;
                    }
                    if (R > r_body) {
                        double dx = q.x - cx;
                        double dy = q.y - cy;
                        double dist = hypot(dx, dy);
                        double limit = R - r_body;
                        if (dist > limit + hard_slop && dist > 1e-6) {
                            double excess = (dist - limit - hard_slop) * 0.5;
                            b->x -= (dx / dist) * excess;
                            b->y -= (dy / dist) * excess;
                        }
                    }
                }
            }

            gb_sanitize_body(b, &world->bounds);
            gb_update_body_cache(b);

            if (b->grab_count == 0 && !any_field_active) {
                double lin_sq = b->vx * b->vx + b->vy * b->vy;
                double ang_sq = b->omega * b->omega;
                if (lin_sq < kGBSleepLinearSpeedSq && ang_sq < kGBSleepAngularSpeedSq) {
                    b->sleep_timer += sub_dt;
                    if (b->sleep_timer >= kGBSleepDelaySec) {
                        b->sleeping = true;
                        b->vx = 0.0;
                        b->vy = 0.0;
                        b->omega = 0.0;
                    }
                } else {
                    b->sleep_timer = 0.0;
                }
            } else {
                b->sleep_timer = 0.0;
            }
        }
    }

    for (size_t i = 0; i < world->body_count; i++) {
        const GBBody *b = &world->bodies[i];
        if (b->active && !b->sleeping) {
            result.any_moving = true;
            break;
        }
    }
    return result;
}
