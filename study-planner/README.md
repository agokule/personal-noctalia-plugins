# Study Planner

Shows the study blocks that `~/.config/scripts/school_mail_events.py` plans, and lets you ask it to change them.
The script reads school emails every morning, saves tests and due dates to calendars, then has Claude plan when to
work on each one around everything on noctalia's calendars. This plugin is how the script reads those calendars, and
how you talk to the planner.

## Plugin

`agokule/study-planner`, with three entries:

- `service`: hands noctalia's calendar events to the script when it asks, runs the script when you ask for a
  change, and publishes the plan to the other entries.
- `panel`: the week's blocks by day (with each day's cycle day and alternating class, such as "Day 3: Spanish"),
  the block in progress with a bar that fills as it goes, the planner's last answer, its warnings, the events
  you said don't apply to you and what it remembers, and a box to tell it what changed. Open it with
  `noctalia msg panel-toggle agokule/study-planner:panel`.
- `launcher`: `/study <what changed>` asks for a new plan and shows the result as a notification. `/study` on its
  own lists the next blocks and opens the panel.

## Usage

Tell the planner what happened in plain words, in the panel or with `/study`: "I didn't get to the chem homework",
"I'm sick today", "I have practice Thursdays 5 to 7", "the essay is done". It moves the remaining work, keeps
recurring things in mind for later plans, and says what it changed. A run takes about a minute.

For an event that doesn't apply to you, say so ("I'm not going to the hackathon", "that quiz is for the other
section"). The planner deletes the script's own school events from the calendar and ignores events on other
calendars, then plans in their time. "I'm going after all" brings one back.

The refresh button replans without a message. The daily email check also replans, but only when a deadline was
added, moved or removed, a block now overlaps something, or ActivityWatch shows the work done on a task is off
from the plan.

From a shell:

```sh
noctalia msg plugin agokule/study-planner:service all replan "I have a dentist appointment Friday at 4"
noctalia msg plugin agokule/study-planner:service all export-calendar /path/to/copy.json
```

`export-calendar` writes noctalia's events from a week ago to five weeks ahead as JSON. The script deletes its copy
as soon as it has read it, since noctalia keeps its own event cache encrypted.

## Settings

- `script`: the planner script, default `~/.config/scripts/school_mail_events.py`. It's run as
  `script --plan --calendar <copy> --request-id <id> [--request <text>]`, and its output goes to `last-run.log` in
  the plugin's data folder.
- `plan_file`: the plan the script saves, default `~/.local/state/school-mail-events/study-plan.json`.

## Requirements

The script and what it needs (`claude` logged in, python-requests). noctalia calendar accounts for the
`school-study` vdir the blocks are written to.
