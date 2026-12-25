<img src="app/RoomPlanSimple/Resources/Assets.xcassets/AppIcon.appiconset/ios-marketing.png" width="96" alt="App icon">

# Scan-to-Plan AR

Scan a room with an iPhone, see where the radiation would be, and plan the job before anyone goes in.

An iPhone app in Swift (RoomPlan, ARKit, RealityKit), built for the METIL Quickstart Winternship.

> **All radiation levels and doses in scanned rooms are SIMULATED.** The Robot survey screen shows real readings that a robot recorded. Nothing here is a clearance to enter a room.

## What it does

1. **Scan** a room with a LiDAR iPhone, or open a saved one.
2. **See** the room as a model on your table: heat map, hot spot, objects.
3. **Plan** a route in and out, or plan how to get the source out.
4. **Play** the plan. When someone would go over the limit, it says why and offers fixes.
5. **Check equipment**: can the machine get through the doors to its spot?
6. **Share** the room live with a teammate, and save the finished plan.

## Where things are

```
app/                    The iPhone app. Open RoomPlanSimple.xcodeproj in Xcode
  RoomPlanSimple/
    App/                Start, home screen, settings
    Scan/               Scanning a room and saving photos
    Rooms/              Saved rooms, versions, the room's 3D shape
    Workspace/          The main AR screen, walkthrough, measuring
    Radiation/          The simulated survey and the heat map
    Planning/           Routes, getting the source out, crew and dose
    Equipment/          Machine catalog, placing them, "Can it get in?"
    Tags/               Names on objects
    Rundown/            The guided summary of a room
    Live/               Working together from two devices
    RobotSurvey/        Real robot readings
    Export/  WiFi/      From the app this one started from
    Resources/          Icon, translations, storyboards, robot data
tools/                  Mac-only helpers, never part of the app
  run_tests.sh          Runs every test
  tests/                One test per part of the app's math
  scan/ hospital/ robot/ identify/ art/
data/                   Test data: robot survey, made-up hospital, photo test
docs/                   PRD, plan, architecture, sources
```

## Run it

1. Open `app/RoomPlanSimple.xcodeproj` in Xcode.
2. Choose your team under Signing & Capabilities.
3. Plug in an iPhone and press Run. Scanning needs LiDAR (a Pro model). Everything else works without it.

## Test it

```
tools/run_tests.sh
```

## Read more

- [What we're building](docs/PRD.md)
- [Milestones](docs/PLAN.md)
- [How it works and the file formats](docs/ARCHITECTURE.md)
- [Where the numbers come from](docs/SOURCES.md)

## Credits

Built on [RoomPlanExampleApp](https://github.com/holg/RoomPlanExampleApp), which is based on Apple's RoomPlan sample. License: [app/LICENSE](app/LICENSE/LICENSE.txt).
