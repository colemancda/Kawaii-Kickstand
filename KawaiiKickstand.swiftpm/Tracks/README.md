# `.swtrack` folder format

Each `name.swtrack` folder is a self-contained course for Apex Run. Version 1 contains:

- `manifest.json`: format name, version, course ID and name, relative paths to the course and track data, and scenery definitions.
- `course.usdz`: the visual course and its embedded materials and textures, in metres with Y up.
- `track.json`: centreline samples, headings, lap length, course width, start, item-box positions, and triangle data for RealityKit's static collision shapes.
- Optional `panorama` names an equirectangular sky image used for the background and ambient lighting. Optional `surfaceColors` maps mesh names to six-digit sRGB color values.
- Optional USDZ scenery models inside the folder, named by `scenery` in the manifest. Each model can have multiple placements with `position` (three metres in world coordinates), optional `rotationY` (radians), optional uniform `scale`, and optional `widthScale` (horizontal multiplier applied after uniform scaling; defaults to 1).

Example scenery entry:

```json
{
  "model": "assets/tree.usdz",
  "placements": [
    { "position": [12.0, 4.0, -35.0], "rotationY": 1.2, "scale": 1.0 }
  ]
}
```

Only relative paths inside the folder are accepted. Each shipped bundle includes a tree, bush and themed prop with separate placement lists. Some bundles also use a single mesh for roadside fences or flower banks. These are visual only: changing their placement does not change course collision, AI, item boxes, or Rainbow Road’s fall behavior.

| Course | Tree | Bush | Third scenery type |
|---|---|---|---|
| Meadow Rise | Meadow oak | Wildflower bush | Windmill |
| Redrock Switchbacks | Desert tree | Desert scrub | Sandstone spire |
| Cloudtop Pass | Snowy conifer | Alpine bush | Snowcapped boulder |
| Rainbow Road | Celestial tree | Nebula bush | Floating star rock |
| Practice Circuit | Circuit conifer | Clipped hedge | Tire stack |
| Greenway Circuit | Greenway oak | Flowering planter | Grandstand |
| Amber Canopy | Autumn maple | Scarlet bush | Mushroom cluster |
| Coral Cove | Tropical palm | Hibiscus bush | Beach boulder |
| Cascade Falls | Basin evergreen | Blue hydrangea | Mossy cascade rock |

The Playground loads the bundles shipped in its `Tracks` folder. Importing an arbitrary `.swtrack` through a file picker, automatic course-list discovery, and authoring tools are not implemented. Rider models, shared race items, controls, and the sky/lighting code belong to the game and are not duplicated in each track.
