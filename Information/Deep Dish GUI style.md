# Deep Dish GUI style

The user's standing rule: NOTHING MAY LOOK AI GENERATED. Keep every layout; make it cleaner and look made by a person.

Figma file qFanVmvsqfeynfKT1OEoZ9, page "Deep Dish UI": frame "Kit" (3:23) and the reference screen "Fishing rods" (3:67).

## Shared code: shared/UITheme.luau (read it first)
Window (cream title sign sizes itself: only set Title.Text, never its Size/Position; Sub is the small line under it), DarkButton(parent, text, primary?),
DarkInput, DarkList, DarkRow, SelectRow, StatBar, Hover, Picture (real 3D models), Line, Label, Stroke, TopButton, phone helpers.
Buttons honour attributes Selected (cream face, ink text) and Off (flat, muted). If a screen has its own button builder, replace it with DarkButton.

## Tokens (UI.Color)
deck #3D2A1E window | raised #523928 cards | plank #6C4D35 plain buttons | well #281B13 inputs, tracks, picture wells | cream #F3E6C8 main text and the face of anything selected |
soft #D9C9AE secondary text | mute #BBA88B hints, disabled | lamp #F2BE4A ONLY the main action, coins, XP | buoy #D65A41 destructive, losses | leaf #9CCB86 gains, done |
trim #AB8156 the oak border | ink #23201A, inkSoft #5F5846, good, bad: text on cream/paper. Rarity, mutation and rod-name colours stay as they are.

## Type
UI.Font.Title = Merriweather Bold: window titles, names, big numbers. UI.Font.Body = Source Sans. UI.Font.Label = Source Sans Semibold: labels, buttons, numbers.
Body 16, labels 15-17, names 18-21, nothing under 14 (phone too). Source Sans sets SMALLER than the old Garamond/Antique: raise sizes by 1-2 where there is room. Only assign .Font for Body/Label; bold Merriweather is .FontFace = UI.Bold.

## Borders and see-through faces (2026-12-29, the user: "way too plain, add a little border, make them a little more transparent")
- A window has one 2 px oak line and a small nail in each free corner. Cards, tiles, buttons, inputs and lists have a thin line. Never two lines round the same thing.
- `UI.Edge(frame, thickness?)` draws the border, `UI.Card(face)` makes a see-through card with its line (solid while it is cream). `UI.GLASS` 0.32 = windows, `UI.CARD` 0.25 = cards. Use these, no numbers of your own.
- Dialogue: the carved board is slightly see-through and the replies have a 2 px carved edge that turns cream when pointed at (`DialoguePanel`).

## Do
- Group by tone and space: deck > raised > well. Two tones deep at most.
- Selected: tabs, rows and tiles turn cream with ink text (recolour every label and icon on them). A card with a model on it keeps its dark face: only its name strip turns cream.
- Sentence case everywhere ("Sell all", "Lure speed", "Equipped"). Plain words. "Buy 10 for 40", not "BUY 10 · 40".
- Radius: window 8, cards 6, buttons 5, inputs 4, small tiles 3, strips 0.
- Pictures of things are the REAL in-game models: rods ReplicatedStorage.RodPreviews.<Id>, baits/lights/lanterns ReplicatedStorage.GearPreviews.<Slot>.<Id>, fish FishBuilder.Get(species), boats from their own model. Full colour, no silhouettes for things the player has. UI.Picture draws them.
- Text over the open world (HUD) needs no panel: cream text with a soft dark TextStroke/UIStroke.

## Less text (the user: "remove unnecessary texts, like the leave boat etc, make it all subtle and minimalistic")
- Cut every line the player does not need in order to act: standing key hints ("Leave the boat", "E to ...") once the action is obvious or already has a prompt, subtitles, intros, taglines, "drag to turn", formulas and how-it-works paragraphs, headings that repeat the title or the tab, labels a picture or number already explains, "coins" after a price that has the coin icon.
- A control hint that a new player truly needs (no other way to learn the key) may stay as a small key + one or two words, shown for a few seconds the first times, then gone. On touch the button itself is the hint.
- Never cut: prices, amounts, errors and reasons why something is refused, the not-saving warning, requirements to unlock, confirmations of destructive actions, tutorial steps, accessibility labels, touch buttons.
- HUD pieces are small and quiet, and show only while they matter. One line beats two. When unsure whether a player would miss it, keep it but make it quieter, and report it.

## Never
Gradients as decoration (UIGradient), glows, sheen, metallic gold, double frames, corner brackets, diamonds (rotated squares), boxes in boxes in boxes, coloured bar down one side of a card, a rule under every heading, ALL CAPS, "A · B" joined strings, "—" as an empty value (write "None yet" or "Not caught"), spaced em dashes in copy, ▲▼› glyph bullets, bouncy Back easing, pulsing for no reason, tiny labels above values where "Label  value" on one line reads better, taglines.

## Must not change
Layout (positions, columns, sizes, order), behaviour, remotes, attributes, instance NAMES that any other script or guide looks up (grep before renaming/removing one), phone branches (PHONE / IsPhone / TouchOnly) and 44 pt tap targets, reduced motion, gamepad selection, performance care (pools, caches).
User decisions to keep: top-bar icons bare (no disc); Rod rack cards slightly see-through, numbers not bars, rod diagonal across the card and fully visible, short lore, rod names in their own colours; no centre-screen shouts; loading screen clean with the jellyfish chef mark; treasure map and quest notices are paper; dialogue is carved wood; cooking GUI is liked as it is; catch line = one text line + small fish + effects, no XP.

## Code rules
Smallest diff that does it; delete dead decoration code, do not leave it switched off. Match the file's style (tabs, --!strict). Comments short, English, only the why. No new modules unless unavoidable.
Stop using the MIGRATION pieces at the end of UITheme (UI.Gold, GoldStroke, GoldCorners, GoldPlate, GoldHeading, Scroll): they get deleted afterwards. Also stop using old colour aliases (parchment, parchment2 on dark, brass, obsidian, edge, gold, line, text, dim): use the names above.

## State on 2026-12-28
Done and seen in Play on desktop and at phone size: every screen, the notice board papers, boat seat tags.
Left: delete the MIGRATION block in UITheme once unused; hangout buttons unseen; world signs (RodStallBuilder, KioskBuilder, IslandBuilder, MarketBuilder) keep the old lettering; bait models for Trench Eel Fillet + Starfall Roe; Figma frames (plan call limit).

## Things a player has not found or bought yet (2026-12-29, our user)
- A place not visited: grey picture, name "???".
- Rods, baits, lights and lanterns: not shown until owned.
- Talks: the whole line writes out, no Continue button.
