# Day View

Your calendars' day as a timeline, laid out like the day view of the iPhone's Calendar app: the month, the week with
today circled in red, the date, the day's all-day events, and its hours with each event as a tinted card in its
calendar's color, side by side where they overlap, and a red line at the current time. Click an event for its
details. It reads the calendars noctalia already syncs (`[calendar]` in the config), so there's nothing to log in to.

## Plugin

`agokule/day-view`, with three entries:

- `panel`: the whole day in a scrolling timeline, opened at the current time (or at the day's first event on other
  days). Clicking an event replaces the day with its details: the title, location, date and times, how long until
  it starts or ends, its calendar, its meeting link with buttons to copy or open it, and its notes. Open it with
  `noctalia msg panel-toggle agokule/day-view:panel`, or on a given day with
  `noctalia msg panel-toggle agokule/day-view:panel 2026-12-25`.
- `bar`: a calendar icon for the bar that opens and closes the panel. Hovering it lists what's left of today.
- `day`: the same view as a desktop widget. Desktop widgets can't scroll, so it shows a window of a few hours that
  starts an hour before now (at the first event on other days). Clicking an event shows its details in the tile, or
  in the panel. Five minutes after you last clicked it, it goes back to today.

## Usage

In both, the week strip picks a day, `‹` and `›` move a day, and `Today` comes back. In the panel, `←` and `→` move a
day too, `t` goes to today, and `Backspace` goes back from an event's details. Esc closes it.

Add the bar widget with a `[widget.<name>]` table of `type = "agokule/day-view:bar"` and its name in one of the bar's
lists, or from the bar's widget settings.

Bind the panel to a key in your compositor, for example in Umbriel or Hyprland:
`noctalia msg panel-toggle agokule/day-view:panel`. Place the tile from the desktop widgets editor; it keeps the same
size whatever it shows, and the shell scales it to the box you draw. The tile draws its own background and border,
so turn off the widget's background in the editor (`background = false` in its `settings`), or the shell frames it
in a second one.

`N more` under the all-day events lists the rest in the panel; in the tile, it opens the panel on that day. In the
tile, an event's notes stop after three lines, and `Show more` opens the event in the panel.

Notes only appear once noctalia passes them to plugins. No release does yet: `noctalia.calendarEvents()` leaves out
the event's description (iCal's `DESCRIPTION`). The plugin reads it from a `description` field as soon as there is
one, and turns Google's HTML descriptions into plain text.

## Settings

For the whole plugin:

- **Accent color**: today, the current-time line and the links. Apple's red by default; a palette role such as
  `primary` follows the theme.
- **Week starts on**: Sunday or Monday.
- **Clock**: 12- or 24-hour. Automatic uses whichever the bar's clock shows, then `[shell] time_format`.
- **Hidden calendars**: calendar names to leave out, such as a holidays calendar.

For the panel, **Hour height** (pixels per hour, 56 by default). For the desktop widget, **Hours shown** (6),
**Hour height** (44), **Width** of its layout (340; the tile scales it), **Show the week**, and whether clicking an
event shows its details in the tile or in the panel.

## Requirements

Calendars set up in noctalia, and `xdg-open` (`xdg-utils`) for opening an event's link.
