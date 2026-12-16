#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../Core/PhysicsWorld.h"

static void assert_all_finite_and_contained(const GBPhysicsWorld *world) {
    for (size_t i = 0; i < world->body_count; i++) {
        const GBBody *b = &world->bodies[i];
        assert(isfinite(b->x) && isfinite(b->y));
        assert(isfinite(b->vx) && isfinite(b->vy));
        assert(isfinite(b->angle) && isfinite(b->omega));
        assert(b->x >= world->bounds.min_x - 5.0);
        assert(b->x <= world->bounds.max_x + 5.0);
        assert(b->y >= world->bounds.min_y - 5.0);
        assert(b->y <= world->bounds.max_y + 5.0);
    }
}

static void test_free_fall_and_wall_bounce(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    gb_world_set_material(&world, 0.75, 0.2, true);
    gb_world_set_gravity(&world, 0.0, 2800.0);

    size_t idx = gb_world_add_body(&world, 1, 200.0, 100.0, 30.0, 30.0, false, false);
    assert(idx == 0);

    bool hit_floor = false;
    double max_impact = 0.0;
    for (int f = 0; f < 180; f++) {
        GBStepResult res = gb_world_step(&world, 1.0 / 60.0);
        if (res.max_impact_speed > max_impact) max_impact = res.max_impact_speed;
        if (world.bodies[idx].y > 755.0) hit_floor = true;
    }

    assert(hit_floor);
    assert(max_impact > 800.0);
    assert_all_finite_and_contained(&world);
    assert(world.bodies[idx].y <= 772.0);
}

static void test_twelve_icon_stack_stability(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 900.0});
    gb_world_set_material(&world, 0.35, 0.45, true);
    gb_world_set_gravity(&world, 0.0, 2800.0);

    for (int i = 0; i < 12; i++) {
        size_t idx = gb_world_add_body(&world, (uintptr_t)(i + 1), 200.0, 60.0 + i * 64.0,
                                       30.0, 30.0, false, false);
        assert(idx != SIZE_MAX);
    }

    for (int f = 0; f < 360; f++) {
        gb_world_step(&world, 1.0 / 60.0);
        assert_all_finite_and_contained(&world);
    }

    assert(world.bodies[11].y > 830.0 && world.bodies[11].y <= 872.0);
}

static void test_off_center_collision_induces_rotation(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    gb_world_set_material(&world, 0.6, 0.4, true);
    gb_world_set_gravity(&world, 0.0, 2800.0);

    size_t bottom = gb_world_add_body(&world, 1, 200.0, 770.0, 30.0, 30.0, false, false);
    size_t top = gb_world_add_body(&world, 2, 224.0, 500.0, 30.0, 30.0, false, false);
    assert(bottom == 0 && top == 1);

    for (int f = 0; f < 120; f++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    assert(fabs(world.bodies[top].angle) > 0.05);
}

static void test_disable_rotation_keeps_upright(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    gb_world_set_material(&world, 0.5, 0.4, false);
    gb_world_set_gravity(&world, 0.0, 2800.0);

    size_t bottom = gb_world_add_body(&world, 1, 200.0, 770.0, 30.0, 30.0, false, false);
    size_t top = gb_world_add_body(&world, 2, 222.0, 500.0, 30.0, 30.0, false, false);
    (void)bottom;

    for (int f = 0; f < 120; f++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    assert(fabs(world.bodies[top].angle) < 1e-3);
    assert(fabs(world.bodies[top].omega) < 1e-6);
}

static void test_multi_touch_grab_and_fling(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    gb_world_set_gravity(&world, 0.0, 0.0);

    size_t icon_a = gb_world_add_body(&world, 10, 100.0, 200.0, 30.0, 30.0, false, false);
    size_t icon_b = gb_world_add_body(&world, 11, 280.0, 200.0, 30.0, 30.0, false, false);

    assert(gb_world_begin_grab_touch(&world, 101, icon_a, 105.0, 200.0));
    assert(gb_world_begin_grab_touch(&world, 202, icon_b, 275.0, 200.0));
    for (int i = 1; i <= 10; i++) {
        gb_world_move_grab_touch(&world, 101, 105.0 + i * 16.0, 200.0 - i * 8.0, 1.0 / 60.0);
        gb_world_move_grab_touch(&world, 202, 275.0 - i * 12.0, 200.0 + i * 10.0, 1.0 / 60.0);
        gb_world_step(&world, 1.0 / 60.0);
    }
    gb_world_end_grab_touch(&world, 101);
    gb_world_end_grab_touch(&world, 202);
    assert(world.bodies[icon_a].grab_count == 0);
    assert(world.bodies[icon_b].grab_count == 0);
    assert(world.bodies[icon_a].vx > 300.0 && world.bodies[icon_a].vy < -100.0);
    assert(world.bodies[icon_b].vx < -200.0 && world.bodies[icon_b].vy > 150.0);
}

static void test_attract_and_repel_fields(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    gb_world_set_gravity(&world, 0.0, 0.0);

    size_t icon = gb_world_add_body(&world, 1, 140.0, 400.0, 30.0, 30.0, false, false);

    // Attract toward (300, 400)
    gb_world_set_field_touch(&world, 1, true, 300.0, 400.0, 4500.0, 40.0);
    for (int f = 0; f < 12; f++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    assert(world.bodies[icon].x > 165.0 && world.bodies[icon].vx > 20.0);

    // Repel from (300, 400)
    world.bodies[icon].x = 220.0;
    world.bodies[icon].vx = 0.0;
    world.bodies[icon].vy = 0.0;
    gb_world_set_field_touch(&world, 1, true, 300.0, 400.0, -5500.0, 40.0);
    for (int f = 0; f < 12; f++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    assert(world.bodies[icon].x < 195.0 && world.bodies[icon].vx < -20.0);
}

static void test_pivot_offset_translation_math(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    size_t idx = gb_world_add_body_with_pivot(&world, 1, 100.0, 200.0,
                                              0.0, -10.0, 30.0, 30.0, false, false);
    assert(idx == 0);
    GBBody *b = &world.bodies[idx];
    double tx = 0.0, ty = 0.0;
    gb_body_view_translation(b, &tx, &ty);
    assert(fabs(tx) < 1e-9 && fabs(ty) < 1e-9);

    b->angle = M_PI;
    b->cos_a = cos(b->angle);
    b->sin_a = sin(b->angle);
    gb_body_view_translation(b, &tx, &ty);
    assert(fabs(tx) < 1e-6 && fabs(ty - (-20.0)) < 1e-6);
}

static void test_sleep_wake_and_render_dirty_skip(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    gb_world_set_material(&world, 0.25, 0.5, true);
    gb_world_set_gravity(&world, 0.0, 2800.0);

    size_t idx = gb_world_add_body(&world, 1, 200.0, 760.0, 30.0, 30.0, false, false);
    double tx = 0.0, ty = 0.0, c = 1.0, s = 0.0;
    assert(gb_body_consume_render_pose(&world.bodies[idx], &tx, &ty, &c, &s));
    assert(!gb_body_consume_render_pose(&world.bodies[idx], &tx, &ty, &c, &s));

    for (int f = 0; f < 180; f++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    assert(world.bodies[idx].sleeping);
    GBStepResult settled = gb_world_step(&world, 1.0 / 60.0);
    assert(!settled.any_moving);

    // Changing gravity significantly wakes the world
    gb_world_set_gravity(&world, 2800.0, 0.0);
    assert(!world.bodies[idx].sleeping);
    GBStepResult woken = gb_world_step(&world, 1.0 / 60.0);
    assert(woken.any_moving);
    assert(gb_body_consume_render_pose(&world.bodies[idx], &tx, &ty, &c, &s));
}

static void test_tap_blast_and_32_body_broadphase(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 430.0, 932.0});
    gb_world_set_gravity(&world, 0.0, 2800.0);

    for (int i = 0; i < 32; i++) {
        double x = 55.0 + (i % 4) * 90.0;
        double y = 120.0 + (i / 4) * 85.0;
        assert(gb_world_add_body(&world, (uintptr_t)(i + 1), x, y, 30.0, 30.0, false, false) != SIZE_MAX);
    }

    gb_world_apply_blast_at(&world, 200.0, 300.0, 900.0);
    for (int f = 0; f < 180; f++) {
        gb_world_step(&world, 1.0 / 60.0);
        assert_all_finite_and_contained(&world);
    }
}

static void test_rounded_corner_containment(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 414.0, 896.0});
    gb_world_set_corner_radii(&world, 0.0, 39.0);
    gb_world_set_material(&world, 0.25, 0.4, true);

    // 1. Drop 64x64 icon diagonally into the bottom-left 39pt rounded corner.
    gb_world_set_gravity(&world, -2200.0, 2200.0);
    size_t corner_idx = gb_world_add_body(&world, 1, 80.0, 810.0, 32.0, 32.0, false, false);
    for (int f = 0; f < 180; f++) {
        gb_world_step(&world, 1.0 / 60.0);
        assert_all_finite_and_contained(&world);
    }
    const GBBody *cb = &world.bodies[corner_idx];
    double r_body = fmin(cb->half_w, cb->half_h) * 0.44;
    double inset_w = fmax(0.0, cb->half_w - r_body);
    double inset_h = fmax(0.0, cb->half_h - r_body);
    static const double kSX[4] = {-1.0, 1.0, 1.0, -1.0};
    static const double kSY[4] = {-1.0, -1.0, 1.0, 1.0};
    for (int k = 0; k < 4; k++) {
        double qx = cb->x + (kSX[k] * inset_w * cb->cos_a - kSY[k] * inset_h * cb->sin_a);
        double qy = cb->y + (kSX[k] * inset_w * cb->sin_a + kSY[k] * inset_h * cb->cos_a);
        if (qx < 39.0 && qy > 857.0) {
            double dist = hypot(qx - 39.0, qy - 857.0);
            assert(dist <= (39.0 - r_body) + 2.0);
        }
    }

    // 2. Drop 64x64 icon straight down in the middle: rests flush against y = 896.0.
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 414.0, 896.0});
    gb_world_set_corner_radii(&world, 0.0, 39.0);
    gb_world_set_material(&world, 0.25, 0.4, false);
    gb_world_set_gravity(&world, 0.0, 2800.0);
    size_t mid_idx = gb_world_add_body(&world, 2, 207.0, 600.0, 32.0, 32.0, false, false);
    for (int f = 0; f < 180; f++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    const GBBody *mb = &world.bodies[mid_idx];
    assert(fabs((mb->y + mb->half_h) - 896.0) < 1.5);
}

static void test_mixed_full_and_mini_app_bodies(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 44.0, 414.0, 896.0});
    gb_world_set_material(&world, 0.50, 0.30, true);
    gb_world_set_gravity(&world, 0.0, 2800.0);

    // 24 full-size icons (60x60) + 32 mini-apps (24x24)
    for (int i = 0; i < 24; i++) {
        double x = 55.0 + (i % 4) * 90.0;
        double y = 120.0 + (i / 4) * 90.0;
        size_t idx = gb_world_add_body(&world, (uintptr_t)(i + 1), x, y, 30.0, 30.0, false, false);
        assert(idx != SIZE_MAX);
        assert(fabs(world.bodies[idx].mass - 1.0) < 1e-9);
    }
    for (int i = 0; i < 32; i++) {
        double x = 50.0 + (i % 8) * 44.0;
        double y = 660.0 + (i / 8) * 44.0;
        size_t idx = gb_world_add_body(&world, (uintptr_t)(100 + i), x, y, 12.0, 12.0, false, false);
        assert(idx != SIZE_MAX);
        assert(world.bodies[idx].mass >= 0.40 && world.bodies[idx].mass < 0.50);
    }

    gb_world_apply_scatter_impulse(&world, 130.0);
    for (int f = 0; f < 360; f++) {
        gb_world_step(&world, 1.0 / 60.0);
        assert_all_finite_and_contained(&world);
    }

    // Padded hit-test on a 24x24 mini-app vs direct hit on a 60x60 icon.
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 400.0, 800.0});
    size_t big = gb_world_add_body(&world, 1, 100.0, 200.0, 30.0, 30.0, false, false);
    size_t mini = gb_world_add_body(&world, 2, 200.0, 200.0, 12.0, 12.0, false, false);
    // 18pt offset from mini center misses exact (12 + 5 = 17) but hits padded (20pt) pass.
    assert(gb_world_hit_test(&world, 218.0, 200.0) == mini);
    // Overlapping big icon direct hit wins pass 1 over a nearby mini-app padded hit.
    size_t mini_near = gb_world_add_body(&world, 3, 125.0, 200.0, 12.0, 12.0, false, false);
    (void)mini_near;
    assert(gb_world_hit_test(&world, 105.0, 200.0) == big);

    // Expanded capacity > 96 bodies.
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 430.0, 932.0});
    for (int i = 0; i < 120; i++) {
        double x = 30.0 + (i % 10) * 38.0;
        double y = 60.0 + (i / 10) * 65.0;
        assert(gb_world_add_body(&world, (uintptr_t)(1000 + i), x, y, 12.0, 12.0, false, false) != SIZE_MAX);
    }
    for (int f = 0; f < 30; f++) {
        gb_world_step(&world, 1.0 / 60.0);
        assert_all_finite_and_contained(&world);
    }
}

static void test_220_body_drawer_stress(void) {
    GBPhysicsWorld *world = calloc(1, sizeof(*world));
    assert(world != NULL);
    gb_world_init(world, (GBWorldBounds){0.0, 44.0, 414.0, 896.0});
    gb_world_set_material(world, 0.50, 0.30, true);
    gb_world_set_gravity(world, 0.0, 2800.0);

    for (int i = 0; i < 24; i++) {
        double x = 50.0 + (i % 4) * 95.0;
        double y = 120.0 + (i / 4) * 85.0;
        assert(gb_world_add_body(world, (uintptr_t)(i + 1), x, y, 29.0, 29.0, false, false) != SIZE_MAX);
    }
    for (int i = 0; i < 196; i++) {
        double x = 22.0 + (i % 14) * 28.0;
        double y = 500.0 + (i / 14) * 26.0;
        assert(gb_world_add_body(world, (uintptr_t)(100 + i), x, y, 12.0, 12.0, false, false) != SIZE_MAX);
    }
    assert(world->body_count == 220);

    gb_world_apply_scatter_impulse(world, 130.0);
    for (int f = 0; f < 120; f++) {
        gb_world_step(world, 1.0 / 60.0);
        assert_all_finite_and_contained(world);
    }
    free(world);
}

static void test_moving_folder_with_spilling_mini_apps(void) {
    GBPhysicsWorld *world = calloc(1, sizeof(*world));
    assert(world != NULL);
    gb_world_init(world, (GBWorldBounds){0.0, 44.0, 414.0, 896.0});
    gb_world_set_material(world, 0.50, 0.30, true);
    gb_world_set_gravity(world, 0.0, 2800.0);

    size_t folder_idx = gb_world_add_body(world, 1, 200.0, 300.0, 30.0, 30.0, false, false);
    assert(folder_idx == 0);

    // 9 overlapping 15x15 mini-apps inside the moving folder + 6 around its perimeter.
    for (int k = 0; k < 15; k++) {
        double cx = 200.0;
        double cy = 300.0;
        if (k < 9) {
            cx = 182.0 + (k % 3) * 18.0;
            cy = 282.0 + (k / 3) * 18.0;
        } else {
            double theta = (double)(k - 9) * 2.3999632297;
            cx = 200.0 + cos(theta) * 38.0;
            cy = 300.0 + sin(theta) * 38.0;
        }
        size_t idx = gb_world_add_body(world, (uintptr_t)(10 + k), cx, cy, 7.5, 7.5, false, false);
        assert(idx != SIZE_MAX);
        double angle = (k == 4) ? 0.5 : atan2(cy - 300.0, cx - 200.0);
        double speed = 90.0 + (double)(k % 4) * 20.0;
        gb_world_nudge_body(world, idx, cos(angle) * speed, sin(angle) * speed - 70.0, 3.5);
    }

    gb_world_apply_scatter_impulse(world, 130.0);
    for (int f = 0; f < 240; f++) {
        gb_world_step(world, 1.0 / 60.0);
        assert_all_finite_and_contained(world);
    }

    // Folder body itself moved under gravity and settled near the floor.
    assert(world->bodies[folder_idx].y > 700.0);
    free(world);
}

static void test_grab_fling_and_hold_decay(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 414.0, 896.0});
    gb_world_set_gravity(&world, 0.0, 0.0);

    // 1. Crisp flick imparts substantial release velocity.
    size_t idx = gb_world_add_body(&world, 1, 120.0, 400.0, 30.0, 30.0, false, false);
    assert(gb_world_begin_grab_touch(&world, 11, idx, 120.0, 400.0));
    for (int i = 1; i <= 5; i++) {
        gb_world_move_grab_touch(&world, 11, 120.0 + i * 24.0, 400.0 - i * 12.0, 1.0 / 60.0);
        gb_world_step(&world, 1.0 / 60.0);
    }
    gb_world_end_grab_touch(&world, 11);
    assert(world.bodies[idx].vx > 700.0 && world.bodies[idx].vy < -300.0);

    // 2. Holding still for > 0.15s before release decays fling velocity cleanly.
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 414.0, 896.0});
    gb_world_set_gravity(&world, 0.0, 0.0);
    idx = gb_world_add_body(&world, 2, 120.0, 400.0, 30.0, 30.0, false, false);
    assert(gb_world_begin_grab_touch(&world, 22, idx, 120.0, 400.0));
    for (int i = 1; i <= 5; i++) {
        gb_world_move_grab_touch(&world, 22, 120.0 + i * 24.0, 400.0, 1.0 / 60.0);
        gb_world_step(&world, 1.0 / 60.0);
    }
    for (int i = 0; i < 15; i++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    gb_world_end_grab_touch(&world, 22);
    assert(fabs(world.bodies[idx].vx) < 80.0);
}

static void test_long_range_field_pull(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 414.0, 896.0});
    gb_world_set_gravity(&world, 0.0, 2800.0);

    // Body resting near floor 300pt away from an upward finger gravity field (non-3D-Touch 1.5x strength).
    size_t idx = gb_world_add_body(&world, 1, 200.0, 750.0, 30.0, 30.0, false, false);
    gb_world_set_field_touch(&world, 1, true, 200.0, 450.0, 4500.0 * 1.5, 44.0);
    for (int f = 0; f < 30; f++) {
        gb_world_step(&world, 1.0 / 60.0);
    }
    assert(world.bodies[idx].vy < -150.0 && world.bodies[idx].y < 720.0);
}

static void test_mini_icons_gentler_gravity(void) {
    GBPhysicsWorld world;
    gb_world_init(&world, (GBWorldBounds){0.0, 0.0, 414.0, 896.0});
    gb_world_set_gravity(&world, 0.0, 2800.0);

    size_t full_idx = gb_world_add_body(&world, 1, 120.0, 100.0, 30.0, 30.0, false, false);
    size_t mini_idx = gb_world_add_body(&world, 2, 280.0, 100.0, 10.0, 10.0, false, false);
    assert(full_idx == 0 && mini_idx == 1);
    assert(fabs(world.bodies[full_idx].gravity_scale - 1.0) < 1e-9);
    assert(fabs(world.bodies[full_idx].extra_damping) < 1e-9);
    assert(world.bodies[mini_idx].gravity_scale < 0.65);
    assert(world.bodies[mini_idx].extra_damping > 0.5);

    for (int f = 0; f < 15; f++) {
        gb_world_step(&world, 1.0 / 60.0);
        assert_all_finite_and_contained(&world);
    }

    assert(world.bodies[mini_idx].y < world.bodies[full_idx].y - 25.0);
    assert(world.bodies[mini_idx].vy < world.bodies[full_idx].vy * 0.75);
}

int main(void) {
    test_free_fall_and_wall_bounce();
    test_twelve_icon_stack_stability();
    test_off_center_collision_induces_rotation();
    test_disable_rotation_keeps_upright();
    test_multi_touch_grab_and_fling();
    test_attract_and_repel_fields();
    test_pivot_offset_translation_math();
    test_sleep_wake_and_render_dirty_skip();
    test_tap_blast_and_32_body_broadphase();
    test_rounded_corner_containment();
    test_mixed_full_and_mini_app_bodies();
    test_220_body_drawer_stress();
    test_moving_folder_with_spilling_mini_apps();
    test_grab_fling_and_hold_decay();
    test_long_range_field_pull();
    test_mini_icons_gentler_gravity();
    printf("PhysicsWorldTests passed\n");
    return 0;
}
