# Study Planner

Shows the study blocks that `~/.config/scripts/school_mail_events.py` plans, and lets you ask it to change them.
The script reads school emails every morning, saves tests and due dates to calendars, then has Claude plan when to
work on each one around everything on noctalia's calendars, which it reads straight from their sources in noctalia's
config. This plugin is how you talk to the planner.

## Plugin

`agokule/study-planner`, with five entries:

- `service`: runs the script when you ask for a change, and publishes the plan to the other entries.
- `panel`: every upcoming block by day (with each day's cycle day and alternating class, such as "Day 3: Spanish"),
  the block in progress with a bar that fills as it goes, the planner's last answer, its warnings, the events
  you said don't apply to you and what it remembers, and a box to tell it what changed. The play button on a block
  starts it right away, the pencil changes when it starts and ends, and the plus at the top starts a block of your own
  (see Usage). Open it with
  `noctalia msg panel-toggle agokule/study-planner:panel`.
- `timer`: a small square in a corner of the screen while a block is going on, with what to work on, its notes and
  due date, and a ring that fills up as the block goes on, with the time left and the block's length in it. It sits
  above every window, fullscreen ones included, and goes away when the block ends. Clicking it opens the panel (it
  hides while the panel is open). The check mark says you finished the block's work early (see Usage). The button in
  its bottom right corner shrinks it to just the time left until the next block starts, and the one in its bottom left
  picks it up to move it.
- `mover`: covers every screen while the timer is being moved. A copy of the timer follows the pointer from screen to
  screen, and a click puts the timer down there. It's pick up and put down rather than press and drag, because a layer
  can't follow a held button. The three-by-three grid of arrows along the top of each screen puts it in a corner, the
  middle of an edge, or the middle of that screen instead, clear of the bar. `Back to the corner` puts the timer back
  where the settings say, and `Cancel` leaves it where it was.
- `launcher`: `/study <what changed>` asks for a new plan and shows the result as a notification. `/study` on its
  own lists the next blocks and opens the panel.

## Usage

Tell the planner what happened in plain words, in the panel or with `/study`: "I didn't get to the chem homework",
"I'm sick today", "I have practice Thursdays 5 to 7", "the essay is done". It moves the remaining work, keeps
recurring things in mind for later plans, and says what it changed. A run takes about a minute.

For an event that doesn't apply to you, say so ("I'm not going to the hackathon", "that quiz is for the other
section"). The planner deletes the script's own school events from the calendar and ignores events on other
calendars, then plans in their time. "I'm going after all" brings one back.

Files can go with a message: a photo of the homework board, a screenshot of ManageBac, an assignment sheet. `Attach`
opens a file picker (images, PDFs, `.docx` and text files, up to 8), and `Paste image` takes an image or copied files
from the clipboard. Ctrl+V only pastes text: noctalia's text box has no image paste, and capturing the key in the
manifest would lose key presses (as of 5.8.0). Pasted images are kept in the plugin's data folder until they're sent.

The two menus above the message box pick the Claude model the planner uses (Fable, Opus, Sonnet or Haiku) and how
much effort it puts in (low to max). They're saved, and apply to every run the plugin starts, the refresh button and
`/study` included, until you change them. "Default" leaves it to the script (Sonnet) and to the model. The daily email
check always uses the script's own model.

The panel can be closed at any time, since it's destroyed as soon as it loses focus. The message and its files stay
until they're sent, and come back if the planner fails. `Attach` closes the panel and reopens it after the picker.

When you finish a block's work before its time is up, press the check mark on the timer. The timer goes away, and
after ten seconds, in which the notification's `Undo` brings it back, the planner is told to count the whole block as
done. If the planner is busy, it's told afterwards. If it fails, the report goes with your next request. Telling the
planner in words that you finished the block going on also makes the timer go away.

To work on a block before its time, press its play button in the panel. It starts right away and lasts as long as it was
planned for, and the timer shows it. A notification's `Undo` puts it back within the first ten seconds; after that the
script moves it in the plan and on the calendars. If another block is going on, it stops there for good, and what you did
of it still counts (from five minutes on). Later blocks in the way wait until this one is over: they start after it and
a ten-minute break, or are dropped if less than twenty minutes would be left of them. Nothing else is replanned
meanwhile.

To work on something the planner didn't plan right now, press the plus at the top of the panel. Pick one of the plan's
tasks (or `Something else`), give the block a name (the task's own name if you leave it empty), say what to do in it if
you like, and set how long it lasts, from 5 minutes to 3 hours. It starts right away, and works like a block started
early: the same `Undo`, and the same for blocks in its way. Since the planner didn't count on it, what you do in it is
extra work on its task, so later plans can plan less of it. `Something else` adds a task to the plan for it.

To change when a block starts and ends, press its pencil and type the times (`17:45`, `1745` and `5:45 pm` all work).
This works for every block that isn't over, the one going on included, on the day it's on; for another day, ask the
planner. Blocks in the way are cut short, moved or dropped in the same way. Later plans leave the block where you put
it, even past the end of the day's work time, unless you ask the planner to change it.

Moving or resizing a block in a calendar app that has the iCloud "Study plan" calendar, such as the iPhone's, does the
same, to any day. It reaches the plan at the next sync (within 15 minutes while a computer is on, or right away with the
cloud button), and a notification says what changed. A time that can't work, such as one that's over already, is put
back. Only the times count: a new title or notes, or a deleted block, are undone the next time the plan changes.

Five minutes after a block you started ends, the script checks with ActivityWatch whether you did the work, and tells
you what it found. If you did it, it counts as done. If not, the planner finds time for what's left, and for what the
blocks it stopped or held up lost (from 15 minutes on). If ActivityWatch couldn't see, because the work was on paper or the computer
was idle, it asks you.

The cloud button gets the newest plan from iCloud right away, without replanning. Plans changed in the Claude app or on
another computer come from there. The script also syncs on every run and every 15 minutes, so the button is only for
when you don't want to wait.

The refresh button replans without a message. The daily email check also replans, but only when a deadline was
added, moved or removed, a block now overlaps something, or ActivityWatch shows the work done on a task is off
from the plan.

From a shell:

```sh
noctalia msg plugin agokule/study-planner:service all replan "I have a dentist appointment Friday at 4"
noctalia msg plugin agokule/study-planner:service all export-calendar /path/to/copy.json
noctalia msg plugin agokule/study-planner:service all options "opus high"   # or "default default"
noctalia msg plugin agokule/study-planner:service all done                  # the check mark on the timer
noctalia msg plugin agokule/study-planner:service all start                 # starts the next block now, or one by uid
noctalia msg plugin agokule/study-planner:service all new '{"title": "Read act 2", "minutes": 45}'   # a block of your own
noctalia msg plugin agokule/study-planner:service all edit '{"start": "17:00", "end": "17:45"}'      # the next block's times
noctalia msg plugin agokule/study-planner:service all sync                  # the cloud button in the panel
```

`new` also takes `"notes"` and `"task"`, a task's ID in the plan file. `edit` takes a `"uid"` for another block.

`export-calendar` writes noctalia's events from a week ago to five weeks ahead as JSON. The script deletes its copy
as soon as it has read it, since noctalia keeps its own event cache encrypted.

## Settings

- `script`: the planner script, default `~/.config/scripts/school_mail_events.py`. It's run as
  `script --plan --calendar <copy> --request-id <id> [--request <text>] [--attach <file>]... [--plan-model <model>]
  [--plan-effort <level>]`, and its output goes to `last-run.log` in the plugin's data folder. The model and effort
  chosen in the panel are kept in `options.json` there. The play buttons run `script --start-block <json>`, the
  forms `script --new-block <json>` and `script --edit-block <json>`, and the cloud button `script --sync`.
- `plan_file`: the plan the script saves, default `~/.local/state/school-mail-events/study-plan.json`.
- `timer`: whether to show the timer during blocks, default on.
- `timer_corner`: which corner it sits in, default bottom right (top right is where notifications show up). Once
  the timer has been moved it stays where it was put, in `timer-position.json` in the plugin's data folder, until
  another corner is picked here, `Back to the corner` is clicked, or
  `noctalia msg plugin agokule/study-planner:service all timer-reset` is run.
- `timer_output`: the screen that's focused when the block starts (the default), or every screen. Once the timer has
  been moved to another screen, it shows on that one for later blocks too, until `Back to the corner`, `timer-reset`,
  another corner or `Every screen` is picked. While that screen is unplugged, the timer goes back to the focused one.
  With `Every screen`, moving the timer moves it on all of them.

## Requirements

The script and what it needs (`claude` logged in, python-requests, and python-pillow for attached images). `zenity` and
`wl-paste` for attachments. noctalia calendar accounts for the
`school-study` vdir the blocks are written to.
