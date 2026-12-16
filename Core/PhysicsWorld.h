#ifndef GRAVIBOARD_PHYSICS_WORLD_H
#define GRAVIBOARD_PHYSICS_WORLD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GB_MAX_BODIES 320
#define GB_MAX_GRABS 5
#define GB_MAX_FIELDS 5
#define GB_MAX_CONTACTS 4096

typedef struct {
    uintptr_t id;
    double home_x;
    double home_y;
    double pivot_ox;
    double pivot_oy;
    double x;
    double y;
    double vx;
    double vy;
    double angle;
    double omega;
    double cos_a;
    double sin_a;
    double aabb_min_x;
    double aabb_min_y;
    double aabb_max_x;
    double aabb_max_y;
    double half_w;
    double half_h;
    double mass;
    double inv_mass;
    double inertia;
    double inv_inertia;
    double restitution;
    double friction;
    double gravity_scale;
    double extra_damping;
    double sleep_timer;
    double last_render_tx;
    double last_render_ty;
    double last_render_angle;
    int grab_count;
    bool sleeping;
    bool render_initialized;
    bool is_widget;
    bool is_dock;
    bool active;
} GBBody;

typedef struct {
    double min_x;
    double min_y;
    double max_x;
    double max_y;
} GBWorldBounds;

typedef struct {
    bool active;
    uintptr_t touch_id;
    double x;
    double y;
    double strength; // > 0 attracts, < 0 repels
    double min_radius;
} GBFieldSlot;

typedef struct {
    bool active;
    uintptr_t touch_id;
    size_t body_index;
    double local_x;
    double local_y;
    double target_x;
    double target_y;
    double release_vx;
    double release_vy;
    double last_move_age;
} GBGrabSlot;

typedef struct {
    int a;
    int b; // -1 for world boundary wall
    double rax;
    double ray;
    double rbx;
    double rby;
    double nx;
    double ny;
    double tx;
    double ty;
    double mass_n;
    double mass_t;
    double bias;
    double friction;
    double jn_acc;
    double jt_acc;
} GBContact;

typedef struct {
    double max_impact_speed;
    bool any_moving;
} GBStepResult;

typedef struct {
    GBBody bodies[GB_MAX_BODIES];
    size_t body_count;
    GBWorldBounds bounds;
    double corner_radius_top;
    double corner_radius_bottom;
    double gravity_x;
    double gravity_y;
    double default_restitution;
    double default_friction;
    double linear_damping;
    bool allow_rotation;
    GBFieldSlot fields[GB_MAX_FIELDS];
    GBGrabSlot grabs[GB_MAX_GRABS];
    GBContact contacts[GB_MAX_CONTACTS];
} GBPhysicsWorld;

void gb_world_init(GBPhysicsWorld *world, GBWorldBounds bounds);
void gb_world_clear(GBPhysicsWorld *world);
void gb_world_wake_all(GBPhysicsWorld *world);

void gb_world_set_material(GBPhysicsWorld *world,
                           double restitution,
                           double friction,
                           bool allow_rotation);

void gb_world_set_damping(GBPhysicsWorld *world, double linear_damping);
void gb_world_set_gravity(GBPhysicsWorld *world, double gx, double gy);
void gb_world_set_corner_radii(GBPhysicsWorld *world, double top_radius, double bottom_radius);

size_t gb_world_add_body_with_pivot(GBPhysicsWorld *world,
                                    uintptr_t id,
                                    double x,
                                    double y,
                                    double pivot_ox,
                                    double pivot_oy,
                                    double half_w,
                                    double half_h,
                                    bool is_widget,
                                    bool is_dock);

size_t gb_world_add_body(GBPhysicsWorld *world,
                         uintptr_t id,
                         double x,
                         double y,
                         double half_w,
                         double half_h,
                         bool is_widget,
                         bool is_dock);

void gb_body_view_translation(const GBBody *body, double *out_tx, double *out_ty);

// Returns true if the body's transform changed enough to warrant a CALayer write,
// updating its cached render pose and outputting translation and cos/sin rotation.
bool gb_body_consume_render_pose(GBBody *body,
                                  double *out_tx,
                                  double *out_ty,
                                  double *out_cos,
                                  double *out_sin);

void gb_world_apply_scatter_impulse(GBPhysicsWorld *world, double strength);
void gb_world_apply_blast_at(GBPhysicsWorld *world, double x, double y, double strength);
void gb_world_nudge_body(GBPhysicsWorld *world,
                         size_t index,
                         double impulse_vx,
                         double impulse_vy,
                         double impulse_omega);

size_t gb_world_hit_test(const GBPhysicsWorld *world, double x, double y);

bool gb_world_begin_grab_touch(GBPhysicsWorld *world,
                               uintptr_t touch_id,
                               size_t body_index,
                               double pointer_x,
                               double pointer_y);
void gb_world_move_grab_touch(GBPhysicsWorld *world,
                              uintptr_t touch_id,
                              double pointer_x,
                              double pointer_y,
                              double dt_sec);
void gb_world_end_grab_touch(GBPhysicsWorld *world, uintptr_t touch_id);
void gb_world_clear_grabs(GBPhysicsWorld *world);

void gb_world_set_field_touch(GBPhysicsWorld *world,
                              uintptr_t touch_id,
                              bool active,
                              double x,
                              double y,
                              double strength,
                              double min_radius);
void gb_world_clear_fields(GBPhysicsWorld *world);

bool gb_world_begin_grab(GBPhysicsWorld *world, size_t body_index, double pointer_x, double pointer_y);
void gb_world_move_grab(GBPhysicsWorld *world, double pointer_x, double pointer_y, double dt_sec);
void gb_world_end_grab(GBPhysicsWorld *world);
void gb_world_set_finger_field(GBPhysicsWorld *world,
                               bool active,
                               double x,
                               double y,
                               double strength,
                               double min_radius);

GBStepResult gb_world_step(GBPhysicsWorld *world, double dt_sec);

#ifdef __cplusplus
}
#endif

#endif
