# Life bag — design

Source: "SHIORI — Life Management & Planning Bag" specification 1.0 (2 January 2027).

## What there is
The fixed Life bag with Dashboard, Daily Planner, Calendar, Habit Tracker, Goals, Memories & Journal and
Weekly Review. One list of categories and one settings sheet serve them all.

## Approaches
1. Real bag/book/page records that the planner draws over. Syncs, but the PC app would show empty
   books, and a bag could be renamed, moved or deleted like any other.
2. Separate files of the iPad's own. Safe, but no copy on the PC.
3. **Chosen:** a built-in bag that is not a library record, with its data in ordinary page records
   (`life-settings`, `life-day-YYYY-MM-DD`) that no item points at. The PC server stores and returns
   them like any page (as it does the template library), and shows nothing.

## Calls made (open decisions of the spec)
- Prayer times are computed on the iPad (no network, no location permission): city list with Amman
  first; methods Jordan, Muslim World League, Umm al-Qura, Egypt, North America.
- Wake and sleep are each "around a prayer" (offset 0 follows the prayer) or a fixed time, and one
  day can differ from the rule.
- A block's time is what counts in totals. Subtasks break it down; they are counted only when the
  block has no time of its own.
- Unfinished tasks of earlier days stay listed under "Carried over" until moved or removed.
- Two devices changing the same day: the newer copy wins.
- Weather comes from Open-Meteo (no account). Only the chosen city's place is sent; asked at most hourly;
  can be turned off. It never changes the plan.

## Records
| id | holds | kept |
|---|---|---|
| `life-settings` | settings, categories, dashboard parts | always |
| `life-day-YYYY-MM-DD` | one planner day | always; only the open day is the workspace |
| `life-calendar` | events (event date and reminder date apart) | until you delete one; past ones can be hidden |
| `life-habits` | habit definitions | until you delete one |
| `life-log-YYYY-MM` | what was done that month | always; each month starts a new one |
| `life-goals` | goals and milestones | until you delete one |
| `life-journal-YYYY-MM-DD` | one entry; photos are library files | always |

- An event's reminder and a habit are *shown* in the planner day (`LifeDay.merged`) and saved there only when
  time is planned, steps are added or the reminder is checked (`kept`). Checking a habit writes its month's log.
  Taking one off a day hides it there; the event or habit stays.
- Deleting a goal unlinks it; its tasks, habits and events stay.
- Habit months are exported as PDF or CSV and also stay in the app.
- A goal shows a percentage only from milestones or one you set.
- The journal's list picture is the chosen one, else the first; "vary" changes the list only.
- New fields of saved records are optional, so older records still open.
