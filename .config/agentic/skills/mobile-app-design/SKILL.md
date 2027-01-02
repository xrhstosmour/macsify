---
name: mobile-app-design
description: >
  Platform-native UI craft and agent-testable architecture for SwiftUI/UIKit,
  Jetpack Compose, Flutter, and React Native apps. Use when designing, building,
  or reviewing mobile app UI where platform convention (HIG/Material), native
  controls, navigation patterns, safe areas, icon systems, or platform motion
  matter, or when structuring screens so their logic is tested and driven
  without a simulator. Complements `web-app-design` (web/product UI), do not
  use this for web dashboards or SaaS apps.
---

# Mobile App Design

Native mobile apps get judged against the platform they run on, not against websites. An iOS app that feels slightly off from Apple's own apps, or an Android app that ignores Material conventions, reads as amateur even if the code is clean. This skill is the platform-specific layer for native SwiftUI/UIKit and Jetpack Compose work, and for Flutter and React Native, plus an architecture that lets an agent verify a screen without a simulator.

## When to use

- Designing, building, or reviewing UI for a native iOS (SwiftUI/UIKit), native Android (Jetpack Compose), Flutter, or React Native app.
- User asks to design a screen, review a flow, or fix something that "feels off" in a mobile app.
- Structuring a new app or screen so its logic is tested headlessly and an agent can drive it, see "8. Testable architecture an agent can drive".

Not for web dashboards or SaaS admin panels, that's `web-app-design`.

## Shared foundation, don't re-derive it

Visual hierarchy, type scale ratios, color-world sourcing, surface elevation, border treatment, and motion timing/easing budgets are craft principles that hold on mobile too. `web-app-design` already covers these in depth, see its "Visual Hierarchy and Composition", "Color Lives Somewhere", "Craft Foundations", and "Polish and Motion" sections. Read it for that foundation. This skill only adds what's genuinely different about native platforms: conventions, controls, navigation, icons, safe areas, and platform-native motion curves.

## 1. Platform conventions come first

iOS follows Apple's Human Interface Guidelines. Android follows Material Design 3. These aren't style options, they're what the platform's own apps do, and users read deviation from them as broken rather than as a deliberate choice.

Don't cross-pollinate idioms. A Material floating action button doesn't belong in an otherwise iOS-flavored screen. Assuming an edge-swipe-back gesture works on Android the way it does on iOS will surprise users, Android's back behavior is governed by the system nav bar and predictive-back, not a screen-edge swipe.

Flutter renders its own widgets rather than wrapping native ones, which means the convention choice is explicit, not inherited for free. Decide upfront: Cupertino widgets for an iOS-first feel, Material widgets for Android-first, or a deliberate per-platform split via `Platform.isIOS`. What breaks trust is mixing both inconsistently within one screen, a Material `Switch` next to a Cupertino-style nav bar.

## 2. Native-controls-first ladder

Mirrors `web-app-design`'s native → primitive → hand-roll ladder, restated for mobile:

1. Platform framework widget first. `Switch`, `Slider`, `Picker`/`DateTimePicker`, segmented control, whether through SwiftUI, Jetpack Compose Material3, or Flutter's Cupertino/Material widget sets, before anything custom-painted. These ship correct touch targets, accessibility labels, haptics, and platform-correct visuals for free.
2. A well-maintained package only for complex stateful patterns the framework doesn't ship, a bottom-sheet picker, a rich date-range picker, a signature pad. Check it's actively maintained and platform-idiomatic before adding it.
3. Hand-roll only as a genuine last resort. Then you owe the full platform behavior contract: correct hit targets (44×44pt iOS / 48×48dp Android minimum), VoiceOver/TalkBack labels, haptic feedback where the platform default has it, and safe-area/notch respect. A custom control missing any of these is broken, not just unpolished.

## 3. Navigation patterns

State the default per platform, generic output leaks in here the same way undecided defaults leak into web navigation, see `web-app-design`'s "The Problem" section on how defaults hide in what feels like infrastructure rather than design.

- iOS: tab bar for top-level destinations, push navigation within a tab, modal sheets for focused tasks that interrupt flow. Sheets present from the bottom and can be dismissed by swipe.
- Android: bottom navigation or a nav drawer for top-level destinations, Material's shared-axis or fade-through transitions between destinations, not iOS-style push-from-the-right for everything.
- Flutter: `go_router` (or `Navigator` directly) with per-platform transition builders, don't let one transition style leak across both platforms just because it was the default that shipped first.

## 4. Icon systems

SF Symbols on iOS/SwiftUI, Material Symbols on Android/Compose. In Flutter, pair a platform-appropriate icon package (`cupertino_icons` for an iOS-flavored screen, Material's built-in icon set for Android) with whichever widget convention that screen already committed to. Never mix icon families within one screen, a Material outlined icon next to an SF Symbol reads as visibly inconsistent even to non-designers.

## 5. Safe areas and adaptive layout

- Respect safe-area insets (notch, Dynamic Island, home indicator, Android status/gesture-nav bars). Content pinned to screen edges without insets gets clipped on real devices even though it looks fine in a fixed-size mock.
- Support dynamic type / accessibility text scaling, layouts that only work at one fixed font size will break for a meaningful fraction of real users.
- Keep primary actions reachable one-handed, bottom third of the screen on phones, not stranded at the top.
- Consider orientation and foldable/tablet layouts where the app plausibly runs there, don't assume portrait-phone-only unless that's a deliberate constraint.
- Give scrolling content insets for every fixed bar above or below it, so a tab bar or sticky footer never hides the last rows.
- Check dark mode contrast on its own, values that pass in light mode often fail on dark surfaces.

## 6. Motion is platform-native, not web-native

iOS motion leans spring-heavy, most system transitions are physical springs, not eased curves. Material 3 has its own emphasis-curve system (`emphasized`, `standard`, `emphasized-decelerate`) with different duration bands than web UI conventions. Don't carry over `web-app-design`'s web cubic-bezier values (`cubic-bezier(0.23, 1, 0.32, 1)`, etc.) unexamined, use `SwiftUI`'s spring APIs, Compose's `Motion` scheme, or Flutter's platform-appropriate curve constants instead.

## 7. Per-stack specifics

- SwiftUI/UIKit: SwiftUI first, UIKit through `UIViewRepresentable` only for what SwiftUI lacks. `@Observable` models over `ObservableObject`, `NavigationStack` with typed paths over the deprecated `NavigationView`. Every screen gets a `#Preview` per state, empty, loading, error, long content, large Dynamic Type, dark mode. `.accessibilityLabel` on icon-only buttons, `.sensoryFeedback` where the system gives haptics.
- Jetpack Compose: Material 3 components and `MaterialTheme` tokens, never hard-coded colors or sizes. Hoist state out of composables, the screen takes state and emits events, the ViewModel exposes one `StateFlow`. Edge-to-edge with `WindowInsets`, predictive back with `PredictiveBackHandler`. `@Preview` per state and font scale, `contentDescription` on every icon that carries meaning, `null` on decorative ones.
- Flutter: one `ThemeData` per platform, `Theme.of(context)` everywhere instead of literals. Adaptive constructors (`Switch.adaptive`, `CircularProgressIndicator.adaptive`) where a single widget should follow the platform. `Semantics` on custom widgets, `MediaQuery.textScalerOf` respected, golden tests for key screens.
- React Native: the platform conventions above still apply, React Native renders native views, so a platform-looking control comes from the platform (`@react-native-community/datetimepicker`, native stack navigation through `react-navigation`'s native stack or `expo-router`) rather than a JS lookalike. `accessibilityLabel` and `accessibilityRole` on every touchable, `useWindowDimensions` and `react-native-safe-area-context` instead of fixed sizes, `Reanimated` for gesture-driven motion so it runs off the JS thread.
- All stacks: localization and right-to-left layouts from the start, logical leading and trailing instead of left and right. Ask for a permission at the moment its feature is used, with a reason, never on first launch. A pressed state changes color, opacity or elevation, never the control's bounds, a shifting layout reads as jitter. A disabled control uses the platform's disabled property, a dimmed look alone still takes taps and reads as enabled to `VoiceOver` and `TalkBack`. An icon that carries meaning has 3:1 contrast against what is behind it.
- Widgets, Live Activities and Lock Screen or home screen controls run in their own process, so they read shared data from the App Group container or the platform's shared storage, never from the app's memory. Decode that data field by field with defaults, in Swift one wrong type, a computed `118.3` in a field read as `Int`, fails the whole decode and blanks the widget. An action there that cannot be undone takes a second tap to confirm.

## 8. Testable architecture an agent can drive

Adapted from Shopify's Reflex (https://shopify.engineering/reflex), a pattern, not a library. An agent writes a screen in minutes, then verifying it through a simulator, a build and a tap script becomes the bottleneck. Make the logic verifiable without the UI:

- A UI-free core. Business logic and every ViewModel live in a module that imports no UI framework and runs headlessly: a pure Swift package, a Kotlin JVM module, a pure Dart package, a plain TypeScript module. Platform capabilities (storage, network, clock, location) come in through constructors, no DI framework.
- Elm-style ViewModels. Each screen has `State`, a public `Action`, an internal `Message`, and one `update` reducer. Views only read `state` and `send` actions, every `if` lives in the ViewModel, never the view.
- An introspection contract. Each ViewModel exposes its name, its state as JSON, and the actions it accepts. A small CLI over the headless core lists screens, prints state and runs an action with a JSON payload, so an agent drives and checks a flow with no simulator. Plain output, no colors or spinners.
- Behavior tests against the contract. Tests send actions and assert on the JSON state. Two native codebases share one behavior suite run against both, which keeps them in parity. Flutter and React Native get the same suite once, against their single core.
- No network in tests. A guard fails any test that makes a real request, every external dependency has a fixture.
- Document the loop in the project. A project skill or `AGENTS.md` section says how to run the CLI, add a fixture and run the suite, so the next agent uses it instead of the simulator.

The simulator and device stay for what only they show: layout, motion, safe areas, gestures and platform integration.

## 9. Build discipline

Verify logic through the headless core first, then the UI in a simulator, emulator or hot-reload, before reaching for custom native modules or platform channels. Drop to native code only when the framework genuinely can't do it, most "I need native code for this" moments are actually a missing platform widget or package, not a real gap. Avoid deprecated platform APIs, both iOS and Android issue clear replacement guidance when something is deprecated, and CI or app-store review can start flagging the old ones on a timeline.

## 10. Verify what ships

Adapted from dimeloper/mobile-app-skills (https://github.com/dimeloper/mobile-app-skills, MIT). A run that exits 0 proves the code ran, only looking at its output proves the screen is right.

- Open every screenshot and golden image a run writes, a green snapshot or golden test is not a review.
- Check the smallest supported device in the longest locale the app ships, often Greek or German, that is where labels clip and wrap.
- Pin the locale in snapshot and golden tests. Number and date formats follow the machine's region otherwise, so the images differ between a laptop and CI.
- Check that the font covers every script the app ships, its bold and italic styles included, a missing glyph falls back to a system font in the middle of a word.
- Seed screenshots and demos with fixture data and a frozen clock, never production data.
- Keep states that exist only for a capture, a seeded account or a forced empty screen, behind a build flag, `--dart-define` in Flutter, so they never reach a release build.
- When a UI test fails on a selector, open its failure screenshot before changing the selector, the screen may show an error that a new selector would hide.
- When the user asks for the best version of a screen, or to beat a named rival, follow "Blind rounds" in `web-app-design`.

## Rules

- Mixing HIG and Material idioms in one app (or one screen) is a tell of not having decided the platform convention.
- A custom-painted control duplicating one the platform already ships is wasted effort and usually loses accessibility behavior in the process.
- Ignoring safe areas is not a minor polish item, it's a bug that only shows up on real hardware.
- Reusing web easing curves and duration bands on mobile is a default, mobile platforms have their own motion language, use it.
- Logic that can only be checked by tapping through a simulator is untestable by an agent, keep it in the headless core behind the state and action contract.
