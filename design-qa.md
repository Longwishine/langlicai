# 盘中交易高亮 Design QA

## Evidence

- Source visual truth: `/Users/longwishine/Documents/代客理财计划/MacPortfolioDashboard/qa-artifacts/regular-session-highlight-china-a.jpeg`
  - Existing product styling with A股 selected while the visible 23:13–00:12 window is outside A股盘中，therefore the chart has no active time-band fill.
- Implementation: `/Users/longwishine/Documents/代客理财计划/MacPortfolioDashboard/qa-artifacts/regular-session-highlight-us.jpeg`
  - Same window and layout with 美股 selected；the visible window is within the US regular session，therefore the warm-yellow time band is active.
- Combined comparison: `/Users/longwishine/Documents/代客理财计划/MacPortfolioDashboard/qa-artifacts/regular-session-highlight-comparison.jpeg`
- Viewport: 1117 × 768 pt for both captures，same installed macOS app window and scroll position.
- Source/implementation pixels: 1117 × 768 JPEG captures；combined comparison is rendered at 4468 × 1536 because AppKit preserved the Retina backing density. Both halves use the same density，so typography，spacing，and color comparisons are normalized.
- State: dark appearance，1-hour/1-minute K-line，highlight enabled；only the selected market changes.

## Full-view comparison

The chart card，watchlist card，sidebar，viewport，control positions，and content density remain stable between the two states. Selecting 美股 changes only the selected segment and adds the intended low-opacity warm-yellow fill behind the plot. K-lines，grid lines，axis labels，missing-data connectors，statistics，and hit targets remain unobstructed.

## Focused-region comparison

The combined image makes the chart control and plot large enough to inspect without an additional crop. The exact label “突出显示盘中交易” is fully visible；A股/美股 are distinct segmented choices；the switch remains visually associated with the label. The yellow fill stays behind the grid and data marks and is materially quieter than positive/negative price colors.

## Findings

- No P0/P1/P2 findings.
- Fonts and typography: existing system font，weights，sizes，and line heights are preserved；no truncation or ellipsis appears in the new Mac control. The iPhone 16 accessibility tree also exposes the complete label，switch，and market selector without shortened text.
- Spacing and layout rhythm: the new row uses the card's existing 9–10 pt radius，compact padding，and segmented-control rhythm. It does not compress the chart or footer statistics.
- Colors and visual tokens: the warm-yellow container and 7.5% plot fill are subtle on the dark background；contrast remains sufficient for chart marks and labels.
- Image quality and asset fidelity: no new raster asset or approximate icon is introduced；the native `sun.haze.fill` symbol matches the existing SF Symbols language.
- Copy and content: the requested control name appears verbatim；A股 and 美股 choices are explicit. Daily/monthly views retain the control in a visibly disabled state because a within-day band is not meaningful there.

## Interaction verification

- A股 selection: active segment changes；the visible US regular-session window is not highlighted.
- 美股 selection: active segment changes；the same window receives the subtle background fill.
- Enable switch: state is persistent through app preferences.
- Market rules: automated tests confirm A股 lunch break and US premarket/postmarket are excluded.
- iPhone compact layout: label and switch occupy their own row，with the full-width market selector below，preventing horizontal truncation.

## Comparison history

- Initial implementation review: no actionable P0/P1/P2 mismatch was found. No visual fix loop was required.

## Follow-up polish

- None required for this release.

final result: passed
