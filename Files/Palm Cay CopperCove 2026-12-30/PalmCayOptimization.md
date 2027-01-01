# Palm Cay · CopperCove
30 December 2026  |  Deep Dish  |  Unpublished Studio preview

[Ground comparison](PalmCayTrails.jpg) · [Coastal comparison](PalmCayCoast.jpg) · [Corrected uphill turn in Play](PlayFinal.jpg)

## Environment

The beach now rises into graded banks with irregular patches of sand, soil and grass. Seven areas of relief break up the inland floor. Five outdoor stairways use uneven dark slabs with fitted landings. The existing buildings, shop and NPC anchors, piers, cave, ridge paths and future tree clearing stayed in place.

The headland retains its height. Broad rock faces have broken contours, layered facets and quieter slate shading. The ground pass replaced 39 blocky rock components across nine mixed prop batches with embedded formations. Twenty inland palms gained broadleaf crowns. Coastal palms remain, with olive and moss greens dominant and scattered rust and burgundy accents. Lighting stayed unchanged.

## Measurements

| Scope                                  | DeepReef before | CopperCove after |    Change |
| -------------------------------------- | --------------: | ---------------: | --------: |
| Affected visible triangles             |         261,745 |          224,592 |    −14.2% |
| Affected visible meshes                |             186 |              185 |        −1 |
| Generated triangles                    |         251,564 |          224,592 |    −10.7% |
| Generated vertices                     |         249,062 |          186,857 |    −25.0% |
| Stair and adjacent rock triangles      |          16,340 |            4,000 |    −75.5% |
| Tree triangles                         |         134,532 |          110,200 |    −18.1% |
| Cliff triangles                        |          34,307 |           32,877 |     −4.2% |
| Generated texture atlases              |               2 |                2 | unchanged |
| Encoded geometry, bytes                |      13,044,028 |       11,077,924 |    −15.1% |
| Storage chunks                         |              68 |               58 |       −10 |
| Visible island parts including preview |             522 |              521 |        −1 |
| Generated Play collision parts         |           2,757 |            2,680 |       −77 |
| Collision definitions                  |           1,567 |            1,595 |       +28 |

The before figure for affected triangles includes 10,181 triangles in the nine original prop batches now represented inside the generated geometry. Unchanged buildings and other unrelated assets are excluded from both triangle totals. Source objects remain available for rollback. The source island still has 2,021 descendants, 1,957 parts, 398 MeshParts, 1,660 collidable parts and four Roblox material types. The client hides replaced originals locally.

The Blender pass culled 2,902 faces verified inside the solid core. Exposed underwater surfaces were retained. The renderer reuses two atlases and keeps precise rendering for the preview. All 185 generated visual meshes have collision, touches and queries disabled. Separate fitted surfaces support gameplay. Simplified wedges offset the cost of new slope supports. Geometry storage excludes collision data and textures. These are geometry and instance measurements. Frame rate, mobile memory and load time were not benchmarked.

## Verification

- Matched Studio Edit views cover stairs, grove, ridge, cave mouth, harbor, shoreline, rear bluff and submerged rock. Edit shows the seabed without the Play water effect.
- A first uphill walk caught a cliff corner. After moving the rock and its collision face together, the largest height change along that test line fell from 4.38 to 0.13 studs.
- In the final Play run, server-controlled copies of the starter character walked five stair runs, two ridge paths and the cave passage both ways with auto-jump disabled. All 16 crossings passed.
- All 1,186 ground samples across 12 lines including piers and approaches found support. All 1,186 triangular collider centers hit within 0.3 studs of the intended plane. All 77 fitted shoulder supports registered a center hit.
- Blender radial checks at one-degree intervals and three-stud depth intervals found no open bearings down to the surveyed seabed. These samples cannot rule out every small seam or collision discrepancy between samples.
- Play loaded 185 preview meshes and hid all 170 matching original batches. Edit restored one preview. The server script matches the local copy. No publishing or quest and NPC interaction tests were performed. The preview remains Studio-only.

Geometry SHA-256 — 5a1dd84df6bab1cb0feaed0fe7c82a3cb58bc36ccbd8cb5e39b58b9a248c1d80
