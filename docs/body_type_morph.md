# body_type_morph -- how the body-type morph works

> Design notes carried verbatim from the delivery headers when the addon was
> conformed into scripts/player/body_type_morph/ (house style keeps file
> headers to three lines; the long notes live here). Source of record:
> EXPERIMENT/body_type_morph_poc/ (gitignored sandbox).

## body_type_builder.gd

Derives a BodyTypeTable from three reference characters that share one rig
(same bone names and hierarchy): the base (Regular), the Teen and the Superhero.
What comes from where:
* joint positions       -> reference rigs (global rest of each bone)
* bone length   (y)     -> reference rigs: distance from the joint to its
"length child" (the child that continues the limb)
* thickness     (x, z)  -> reference meshes: cross-section extent of the
vertices dominated by the bone, measured in the
bone's own frame, as a ratio against the base mesh
Bones with too few vertices to measure reliably (fingers, leaf bones) inherit
the thickness of their nearest measured ancestor. Bones that the base mesh has
but a reference does not (a reference that is cut off, as the female Superhero
is in some copies of the project, which ship its upper body as the full body)
get ok = 0, which means "leave this part unchanged in that direction".

## body_type_character.gd

Drop-in body-type morph for one skinned character.
Give it the character to display (the Regular body type, whose mesh is used)
and the two reference scenes; it then
1. derives a BodyTypeTable from the three characters (or uses the one you set),
2. replaces each skinned mesh by a copy with body-type blend shapes,
3. adds a BodyTypeModifier to the skeleton (joint positions),
4. loads the animation library you set (animation_library), if any,
and exposes one slider, `value`: 0 = Teen, 0.5 = Regular, 1 = Superhero, a
`height` scale of its own, and with `part_groups` one slider per part.
Mesh and corrections. The Regular mesh is moved by two things: the joints go
to the interpolated reference rig, and a blend shape moves the surface. The
blend shape alone would only scale each bone's region about its joint, which
gets the muscles of the Superhero wrong (up to 5 cm) and pushes a wider foot
down into the floor. `use_correctives` therefore replaces it, vertex by
vertex, with the baked displacement (BodyTypeCorrectives,
correctives/regular_characters.res) that puts the vertex on the real Teen /
Superhero surface at the end of the slider. Measured in the rest pose, the
morphed mesh is then 0.06 to 0.19 mm (mean) from the real characters at the
ends. Build a correction file for other characters with
morph_poc/dev/bake_correctives.py.
Skin weights. A corrected vertex lies on the real Teen / Superhero surface
in the rest pose, but it keeps the skin weights of the Regular mesh, and the
meshes are weighted differently where parts meet: the rib cage under the
armpit hangs on the upper arm in the Regular male and on the chest in the
Superhero, so with the arms down that patch ends up centimetres away from
the real body. `blend_weights` therefore blends the weights too, towards
those the real mesh has under the vertex (baked with the corrections): the
Regular meshes are rebuilt with the weights of the slider state.
The correction was baked for the Regular weights and the Regular skin
binds, where the rig layer's joint offsets carry every vertex along. With
other weights a vertex follows other joints, so the rebuilt mesh also lets
the skin binds follow the joints (_update_binds): the bind of a bone is
moved by the shift of its joint, and two blend shapes per part group
(BodyTypeMesh.bind_shape_name) add back the drift the Regular binds would
have given (_bind_shapes). The rest surface is therefore what it was at
every slider position, whatever the weights are, and in an animation a
vertex turns about the joint it belongs to at the real Teen / Superhero: at
the ends of the slider the skin is theirs, weight for weight and joint for
joint (measured on the whole animation library, male: 0.54 mm mean and
7.7 mm at the worst vertex from the real character in the same pose; with
the imported binds and the Regular weights 1.7 mm and up to 43 mm on ten
instants). Attached props keep the binds as imported (they have no bind
shapes), which is right for hair: it travels with the joint of the head.
`mesh_mode` selects what is drawn. The skeleton and the joint layer are the
same in every mode; only the mesh that carries the skin changes.
Morph Regular mesh    one mesh (the Regular character's) whose blend shapes
move it towards the other two body types. It moves
smoothly with the slider.
Nearest real mesh      the three real meshes are prepared, each with blend
shapes relative to its own shape, and the one closest
to the slider state is shown (BodyTypeTable.
closest_type): below 0.25 the Teen mesh, from 0.25 to
0.75 the Regular mesh, above 0.75 the Superhero mesh.
The meshes have different vertex layouts and cannot
be blended into each other, so the change at 0.25
and 0.75 is a jump as large as the difference
between morphed and real mesh there (centimetres).
Real mesh near the     the morphed Regular mesh everywhere except within
body types           `swap_window` of 0, 0.5 and 1, where the real mesh
of that body type is shown. Near the three body
types morphed and real mesh are nearly the same, so
the jump at the edge of the window is a few
millimetres (head top) instead of centimetres. With
per-part sliders the real mesh is shown only while
every part is in the window of the same body type.
In the two swapping modes the outgoing mesh dissolves over `cross_fade`
seconds while the next one is already drawn (`cross_fade` 0 = switch at
once). That needs materials that can become transparent: the pack's
ShaderMaterials are used with a fade uniform added to a copy of their
shader, BaseMaterial3D with alpha transparency. A mesh with a
material_override (flat silhouette) cannot fade and switches at once.
Floor. `feet_on_floor` (on) moves the whole character up or down by the few
millimetres the sole of the morphed mesh would otherwise sink below or rise
above the sole of the Regular character, so the feet stay on one floor at
every slider position. The Regular position (0.5) is never moved. While an
animation of the library is assigned, the ground alignment does this instead
for the lowest point the feet reach in that animation.
Animations. Set `animation_library` (the scene of an animation library, such
as Quaternius' Universal Animation Library) and the character gets an
AnimationPlayer that plays it through BodyTypeRetarget: every animation is
converted once for this character's rig, and with `ground_align` the lowest
sole point of an animation is put on the floor. The conversion follows the
Regular rig; when the sliders move the joints, the animation still plays
(every bone keeps turning around its own joint), only the ground alignment
is measured again, once the sliders have rested for `ground_delay` seconds
(about 30 ms per animation) and eased in over `ground_blend` seconds.
For independent per-part sliders set `part_groups` to true and write into
`group_values`, e.g. {"Head": 0.0}.

## body_type_correctives.gd

Baked per-vertex corrections of the mesh layer (BodyTypeMesh).
The thickness blend shapes scale the region of every bone about its joint.
That reproduces the Teen and the Superhero bodies only as far as "other joint
positions and other thickness" goes. It cannot make a muscle bulge where the
Regular body is flat, and it pushes the sole of a wider foot below the floor,
because the foot joint is above the sole and scaling about the joint moves the
sole down as much as it moves the top of the foot up.
This resource holds, for every vertex of the Regular characters' meshes, the
displacement the vertex needs to lie exactly on the surface of the real Teen
and Superhero mesh when the slider is at that end. tools/bake_correctives.py
measures it (nearest point on the reference surface) from a dump that
morph_poc/dev/dump_bake.gd writes; BodyTypeMesh.build puts it into the blend
shapes in place of the thickness delta. Between the body types the blend shape
interpolates linearly, as before.
A vertex is found by its position in the mesh (bins of 10 micrometres), not
by its index, so the data still fits when the meshes are re-imported and the
vertices come out in another order. A vertex without a record (a hairstyle, a
part the reference does not have) keeps the thickness delta.
Version 2 files also carry the skin weights (rows, w_own, w_teen, w_hero): a
corrected vertex lies on the real Teen / Superhero surface in the rest pose,
but with the weights of the Regular mesh it moves differently as soon as the
pose bends where the two meshes are weighted differently (the rib cage under
the armpit, bound to the upper arm in one mesh and to the chest in the
other). BodyTypeCharacter blends the weights towards those of the surface
under the vertex, like the blend shapes.

## body_type_mesh.gd

Mesh layer of the body-type morph: turns the per-bone thickness scales of a
BodyTypeTable (and, for the Regular meshes, the baked corrections of a
BodyTypeCorrectives) into blend shapes on a copy of a character's mesh.
For a vertex v with skin weights w_i (sum = 1), bone bind transforms B_i
(inverse global rest) and per-axis scales s_i, the thickness morph puts the
vertex at
v' = sum_i  w_i * B_i^-1 * ( s_i * (B_i * v) )
i.e. every bone scales its own region about its own joint, in the bone's own
axes, and the skin weights blend the regions. That is linear in the scales,
so the result at any slider position is a linear blend between the base mesh
and its scaled extremes, which is exactly what a blend shape does.
With corrections (BodyTypeCorrectives) the displacement of a Regular mesh at
the Teen and at the Superhero end is replaced vertex by vertex by the exact
one that puts the vertex on the surface of the real Teen / Superhero mesh.
Vertices without a record keep the thickness delta. The normals are then
recomputed from the corrected geometry.
Joint positions are handled by BodyTypeModifier, not here. Using the mesh
instead of bone scale matters: non-uniform bone scale would be inherited by
rotated child bones (shear, and animation would bend limbs in slightly wrong
directions).
One blend shape per other body type is created per bone group (Teen and
Superhero when the Regular mesh is the base), so that groups can be driven by
independent sliders. With the default single group "Body" there are just two
shapes.
With several groups every vertex has a "share" for each group: the fraction
of its displacement that the group's slider drives. A vertex that hangs on
bones of one group only would follow that group's slider alone, and where
two groups meet (armpit, crotch, neck) neighbouring vertices would then move
by very different amounts as soon as the sliders differ, which stretches the
few edges between them. The shares are therefore blurred across the mesh
edges in a zone around such boundaries (OPT_SEAM_RINGS), so that one group's
slider influence fades out over a few centimetres instead of within one edge.
`base` is the body type of the mesh that is passed in. The scales it needs
are the ratios between that type and the shape's type (BodyTypeTable.
scale_between), so the Teen and the Superhero meshes can be prepared the same
way for the "nearest real mesh" mode of BodyTypeCharacter: shown at their own
body type they are the untouched reference meshes.

## body_type_modifier.gd

Rig layer of the body-type morph: moves the joints to the interpolated
reference rig while keeping the animation intact.
For every bone the table gives a target offset from its parent joint (in the
parent's rest frame). The bone's animated local pose is shifted by the
difference between that target and the base rest offset:
new_position = animated_position + (target_offset - rest_offset)
Only the position changes, so the animation's rotation (and scale) deltas
relative to the rest pose are preserved exactly: every bone still rotates
around its own joint, wherever the morph has moved it. That is the same result
as playing the animation on the target rig, and it has none of the shear that
non-uniform bone scaling would cause.
A joint that the animation moves away from its rest position (the hips in
most animations) keeps moving in proportion to the length of its offset: the
displacement is multiplied by (length of the target offset / length of the
rest offset), so the hips of a shorter body bob and sway less, exactly as if
the animation had been made for that body. The retargeting of an animation
library (BodyTypeRetarget) scales a displacement by the same ratio.
`height` is a separate slider: it scales the whole skeleton uniformly about
the floor point (`height_pivot`, the origin of the skeleton), by scaling the
skeleton node itself. Uniform scale is the one scaling the skin can do
without shear, and because the pivot is on the floor the feet stay on it. A
translation the root bone carries (the ground alignment of an animation) is
scaled with it. Scaling the root BONE instead does not work: the engine's
skinning does not follow a bone scale (measured in 4.3: with any height but
1 the character stops being drawn).
The thickness of the body is NOT done here; it is a mesh blend shape
(BodyTypeMesh). This node only relocates joints.
Godot uploads the skin once per frame in which some bone pose was written,
restores the unmodified poses afterwards and keeps the uploaded skeleton for
as long as nothing is written again. A pass in which every offset is zero
(slider exactly in the middle, or a part set back to its base type) would
therefore write nothing and leave the skin of the previous slider position on
screen. Every change of the slider asks for one update explicitly
(_wake_skeleton), so that the "no offset" state is uploaded too.
Because the engine hands the unmodified poses back to scripts, the poses the
skin actually gets (animation plus this layer) are not readable from the
skeleton; eval_globals computes them.

## body_type_retarget.gd

Makes the animations of an animation library fit a character of the pack.
The Universal Animation Library was animated on its own mannequin. Its
skeleton has the same 65 joints as the characters, but other proportions
(bone lengths differ by 0.8 to 1.6) and another rest pose: measured in
Godot, the upper arms and hands of the imported characters are rolled 90
degrees and the legs and feet 180 degrees against the mannequin. In Godot
4.3 and later a key of a bone track IS the bone's local transform, so
playing the library's tracks unchanged would stretch every character to the
mannequin's bone lengths and twist every limb. Every animation is therefore
converted once for the character that plays it:
rotation     q' = inverse(K(parent)) * q * K(bone), where K(bone) is the
change of basis from the mannequin's bone to the character's
at rest (inverse of the mannequin's world rest rotation times
the character's). Every bone then makes the same turn in the
world, relative to its own rest orientation, as on the
mannequin, and the library's T-pose is exactly the character's
rest pose.
position     the character's own rest offset plus the mannequin's
displacement of the joint from its parent joint, turned into
the character's frame and multiplied by the ratio of the two
bone lengths: the hips of a shorter body bob and sway less,
which helps to keep the feet on the floor in a walk. Bones
the animation does not move keep their own length exactly.
scale        unchanged.
Position keys of bone tracks are multiplied by Skeleton3D.motion_scale when
they are played; the pack's characters have their hip height there and the
mannequin has 1, so the keys are written in the character's units.
The mannequin's bones carry Unreal names (pelvis, upperarm_l, ...) and the
characters' carry Godot's humanoid names (Hips, LeftUpperArm, ...); see
humanoid_name.
Ground alignment (align_to_ground): copying the mannequin's rotations onto
legs of other lengths puts the feet of a crouch or a stride a few centimetres
above or below the mannequin's floor (measured on the six characters: -31 to
+31 mm). The lowest sole vertex is therefore sampled over the whole animation
and the difference is written into the position track of the root bone, once
per animation. It costs about 30 ms per animation, so it is not repeated on
every tick of a slider; BodyTypeCharacter measures again when the sliders
come to rest and bridges the time with the sole correction of the mesh layer.

## body_type_table.gd

Per-bone data for the body-type morph.
For every bone of the BASE character (the one whose mesh is shown) the table
stores, for each reference body type (Teen, Superhero):
* the joint position in that reference rig (global rest, skeleton space)
* the same as a LOCAL offset from the parent joint, expressed in the parent's
rest frame (this is what the rig layer applies)
* a per-axis scale (x, y, z) in the base bone's own frame, measured from the
reference mesh: x/z are cross-section thickness, y is bone length
and an "ok" flag telling whether the reference actually contained that part
(it is 0 for the legs when the reference is cut off, as the female Superhero
is in copies of the project that ship its upper body as the full body).
The Regular body type is the base itself (position unchanged, scale 1), so the
slider value 0.5 reproduces the untouched character.
A slider value maps to two weights:
value in [0, 0.5]  ->  Teen weight       = 1 - 2 * value
value in [0.5, 1]  ->  Superhero weight  = 2 * value - 1
With `ease_slider` on (default) each weight is passed through smoothstep, so
the motion slows to a stop at all three body types instead of changing speed
and direction abruptly in the Regular position (the Teen half moves the body
about ten times as far as the Superhero half).
The scales are stored relative to Regular, but any body type can be the mesh
that is shown (BodyTypeCharacter.mesh_mode): scale_between() turns the stored
ratios into the ratio between two arbitrary types, and closest_type() tells
which real mesh represents a set of slider values best.

