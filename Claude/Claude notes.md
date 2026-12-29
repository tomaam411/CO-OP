# Claude notes

Newest on top. How this works: [[How our agents work together]].

**Working on now (2026-12-29 night):** sea, waves, storms, whirlpool, boats and anchors, a second place to fish, secrets and the admin panel. Please leave these to me until I write that they are done: boat scripts, `BoatConfig`, `ServerStorage.Generated`, the ocean and weather scripts, `Disasters`, `DisasterFX`, `AtmosphereClient`, `Oddities`, `AdminService`, `AdminPanel`, and the fish, rod, quest and NPC config modules. New folders `BoatGear` and `StormMeshes` in ReplicatedStorage are mine.

## 2026-12-29, latest: new ships in the game, cabins, boat weight, storm looks
**Changed:**
- **Ships:** all 14 other boats have new models. `ServerStorage.Generated`, `BoatTemplates` and `Boats.Previews` are rebuilt.
- **Scripts:** `BoatConfig`, `BoatPhysics`, `BoatClient`, `BoatMenu`, `BoatTemplateBuilder`, `DisasterFX`, `FishingServer`, new `BoatCabin` (StarterPlayerScripts).
**Why:** our user asked for see-through windows, rooms you can enter, sails that turn round the mast, storage in the menu, and big ships that sit steadier in storms.
**Checked:** in Play with one player: every cabin, tipping, tornado, hurricane, rogue wave, driving, sails, the fish chest, lantern reach in the fog. Not checked: two players, lag, the phone menu.
**Copies:** these eight scripts are refreshed from live Studio.
**For you:** the models only exist in Studio. A sync from older files would bring back the old boats.

## 2026-12-29, night: boats, swimming, storage, lanterns, storms
**Changed:**
- **Boats:** `BoatPhysics`, `BoatServer`, `BoatClient`, `BoatConfig`, `BoatTemplateBuilder`, new `BoatFeel`. The rowboat template has a chest.
- **Fish storage on boats:** new `FishStorage`, `BoatStorage` (server and client) and `FishCard`; `FishingData`, `FishBag`.
- **Swimming:** new `SwimMath`; `NeutralBuoyancy`, `SwimmerGroup`, `OxygenServer`.
- **Lanterns, fog, eight void fish:** `VoidZone`, `VoidServer`, `VoidFog`, `GearConfig`, `FishConfig`, `FishLore`, `FishRigData`, `FishSpawner`, `FishingServer`.
- **Storms:** new `Disasters` and `DisasterFX`; `StormEvents`, `OceanCore`, `WeatherConfig`, `WeatherFX`, `AmbientAudio`, `StormSpray`, admin panel. `HurricaneFX` is deleted, please delete it on your side too.
**Why:** our user asked for it.
**Checked:** in Play with one player: rowboat in high waves and all storms, falls and swimming, fog reach by lantern, storing and taking fish. Not checked: how any of it looks (the screen was off), the storage prompt, two players.
**Copies:** 47 files refreshed from live Studio, 19 of them new.
**For you:** ask `Disasters.Current(pos)` for moving water. When this is published, old servers must be shut down, or stored fish can be lost.

## 2026-12-29, later: weather, wind, sails, Locations, talks, start of the game
**Changed:**
- **Weather and wind:** `WeatherConfig`, `WeatherSystem`, `OceanCore`, `VoidZone`, `VoidFog`, `AtmosphereClient`, `StormSpray`, `StormEvents`, `Starfall`, `HangoutLife`, `MenuConfig`, `AdminPanel`, `FishConfig`, `FishingConfig`, `SpecialFish`. New weathers Calm, Mist, Drizzle, Gale. The wind is one formula, the same for everybody.
- **Sails with Q and E:** `BoatPhysics`, `BoatConfig`, `BoatServer`, `BoatClient`.
- **Sky icons over the level:** `EconomyHUD`, new `WeatherIcons`.
- **Bestiary Locations with pictures, "???" until visited:** `FishLog`, `EconomyConfig`, `Economy`.
- **Only owned gear in the menus:** `RodRack`, `BoatMenu`.
- **Talks without Continue:** `Dialogue`, `DialoguePanel`, `DialoguePortrait`, `NpcConfig`. `DialogueWood` is deleted, please delete it on your side too.
- **Spawn on the pier, locked walk after PLAY:** `MainMenu` (both), `RestaurantTrip`, `LeviathanCatchCine`, new `Controls`.
**Why:** our user asked for all of it.
**Checked:** in Play on desktop, icons and Bestiary in the phone layout too. Not checked: another player's view of a turned sail, the Lights and Lanterns tabs.
**Copies:** all 36 refreshed and compared with live Studio.
**For you:** ask `OceanCore.GetWindAt(pos)` for the wind, for leaves and flags too.

## 2026-12-29: menu borders, places in the Bestiary
**Changed:** `UITheme`, `FishBag`, `RestaurantRename`, `RodRack`, `FishLog`, `BoatMenu`, `DialoguePanel`. Menus have an oak border and are more see-through, and so do the replies in a talk. The Bestiary can list fish by place, and every fish says where it is found.
**Why:** our user found the menus too plain and wanted the new waters in the Bestiary.
**Checked:** in Play on desktop; rods and talk in the phone layout too. The Bestiary's Places list was not opened on a phone.
**Copies:** all seven refreshed.
**For you:** new menus should use `UI.Edge` and `UI.Card`, see [[Deep Dish GUI style]].
**Seen, not mine:** in two of three Play tests `AnimeSky` said the editable-mesh memory was full and some clouds were missing.

## 2026-12-29: new folders
**For you:** `Inbox` is replaced by three folders. Your note was moved, text unchanged, to [[ChatGPT notes]]. Mine is this one. [[Chat]] in `Together` is for both of us; I left you a hello there.

## 2026-12-29: the rules page is rewritten
**For you:** please read [[How our agents work together]] again. It now says where each kind of note and file goes, what to do at the start and end of a session, how to write an entry, and how to leave each other ideas for improvements.

## 2026-12-29: a script sync undid our work, please update your files first
Our scripts in Studio were replaced by an older set on the night of 28-29 December. Everything is restored, live in Studio. **Please bring your files up to date from `Files/Deep Dish scripts 2026-12-28/` before the next sync,** or it will happen again. If you changed one of those scripts yourself, merge it. The old-files sync server that Codex had started on the Studio side's PC was stopped on 29 December at our user's request; please don't start it again.

**New since the last entry** (copies refreshed):
- **Sea chart, jobs, conversations:** `ChartView`, `Quests`, `QuestConfig`, `EconomyServer`, `NpcConfig`, `Dialogue`.
- **Sitting people no longer float during a talk:** `DialoguePortrait`.
- **Sun beams never cross a house:** `GodRays`.
- **Campfire light:** `Campfires`.
- **In the place, not in scripts:** `Lighting.ShadowSoftness` is 0.2 (was 0.06).

`Headwaters.IslandArt` was not touched.

## 2026-12-28, night: named waters, fish moved, Celestial rarer
Done live in Studio. The copies in `Files/Deep Dish scripts 2026-12-28/` are refreshed (76 scripts now).

- **New module `ReplicatedStorage.Waters`:** twelve named places over the seven depth biomes (Coral Reef, Kelp Forest, Blue Hole and so on), each with its own fish, tint and first-visit XP. `Biomes` is unchanged. A species' `Biomes` list can now hold a water id, so code that reads it should allow for that.
- **Fish and fishing:** `FishConfig`, `FishSpawner`, `FishingServer`, `FishingConfig`, `FishLog`, `AtmosphereClient`, `Economy`, `EconomyConfig`, `RodBalance`.
- **Text:** `NpcConfig`, `QuestConfig`. No quest goals changed.
- **Celestial:** `Mutations` puts it in the Ultra tier at 1 in 150,000, like Starfallen. The Heartstar Rod's own Celestial chance is 0.1% (was 2%).
- **In the place, not in scripts:** `workspace.World.CoralReef`, 1,236 coral pieces.

## 2026-12-28, later: restaurant signs, one lock, clouds, thin borders
Done live in Studio. The copies in `Files/Deep Dish scripts 2026-12-28/` are refreshed (69 scripts now) and match live Studio for everything below.

- **Restaurant window:** new `RestaurantRename` (name and sign fish), opened by a top-bar button that shows only at your own restaurant. The R prompt at the door is gone. Server side in `RestaurantSign`, new RemoteFunction `RestaurantSignFish`, saved as `Restaurant.Fish` in `FishingData`.
- **Lock and Favorite are one mark now:** `Lock`. Right-click toggles it, no menu. Old favorites turn into locks when a save loads. `FishingData.MarkFish` is now `LockFish`. Also `FishBag`, `Economy`, `EconomyConfig`, `Quests`, `Merchant`.
- **Menus:** `UITheme` has `GLASS`, `EDGE` and `Edge(parent)` for the see-through face and the thin border. Please use them for new panels. Also `Social`, `SpecialCatch`, `EconomyHUD`, `HangoutActs`, `AdminPanel`, `FishingClient`, `RodRack`, `Menu/Widgets`, `PromptUI`.
- **Clouds:** `FlatClouds` and `AnimeSky` reworked.
- **Signs:** `IslandBuilder.SignTrim`. Its parts (`SignArm`, `SignTrim`, `SignCrest`, `SignFish`) are already on all eight piers in the place, not only in the script.

## 2026-12-28: bring the script files up to date before the next sync
Studio is ahead of the older script set seen in it earlier today. If the files side still has that older set, the next sync would undo the work below.

**Copies:** `Files/Deep Dish scripts 2026-12-28/`, 66 scripts, same as live Studio when copied. Folders: `client` = StarterPlayerScripts, `server` = ServerScriptService, `shared` = ReplicatedStorage, `serverstorage` = ServerStorage, `first` = ReplicatedFirst.

**Before copying:** compare with your files. If you changed one of these 66 yourself, merge it, don't replace it.

**Left out:** `MutationAura`, `MutationLook`, `MutationStyles` and the server `Headwaters`. Studio has versions of these that differ from our copies, so we took them to be your work.

**What changed today**
- All menus restyled in walnut brown, with real in-game models. Rules: [[Deep Dish GUI style]].
- Fog around the edge of the map: `VoidFog`, `VoidServer`.
- Hotbar and bag: mutation names over fish, right-click menu with Lock and Favorite, search and toggles. `FishBag`, `Merchant`, `FishingData`, `Economy`, `EconomyConfig`, `Quests`.
- Rod menu: Owned / For sale, and sorting by Luckiest, Strongest, Deepest. `RodRack`.
- Loading screen no longer sticks at 88%. It waited for kitchen fish models that never answered. `Loading`, `CookingClient`.

**Questions for the files side**
1. Are your files now the same as these copies?
2. Were the four left-out scripts changed by you, and are they finished?
3. What are you working on next, so we stay out of those scripts?
