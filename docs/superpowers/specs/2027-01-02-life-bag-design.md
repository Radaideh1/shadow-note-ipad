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
   that no item points at. The server stores and returns them like any page (as it does the template library).

The first version named and filled these records its own way. Since `IPAD-LIFE-SYNC.md` (2 January 2027) the iPad
writes them exactly as the PC does; the reference is `docs/FORMAT.md` of the PC repository, "The Life bag".

## Calls made (open decisions of the spec)
- Prayer times are computed on the iPad (no network, no location permission), with the PC's formula to the minute:
  11 methods, Hanafi Asr, minutes added to each prayer, and the device's own time zone.
- The day goes from Fajr to an hour after Isha, around prayers you choose, or by fixed times; one day can differ.
- "Today" stays the day before until its sleep time, before noon: two devices never write one evening into two days.
- Time is given to a task (or one of its steps) in a period, inside the task itself. What an event or a habit has on
  a day stands in the day's `extra`, by its id; events and habits are never written among the tasks.
- Unfinished tasks of earlier days stay listed under "Carried over" until moved or removed.
- Two devices changing one day or one month offline: the newer copy, with what only the older one has. A task deleted
  on one of them can come back; that is better than losing one.
- Weather comes from Open-Meteo (no account). Only the chosen city's place is sent; asked at most hourly;
  can be turned off. It never changes the plan.

## Records
| id | holds |
|---|---|
| `life-set` | settings; only what was changed |
| `life-d-YYYY-MM-DD` | one planner day |
| `life-e-ID`, `life-h-ID`, `life-g-ID` | one event, habit, goal; deleted ones stay, marked |
| `life-m-YYYY-MM` | habits done that month; `part` (amounts below the target) is the iPad's own |
| `life-w-YYYY-MM-DD` | the note of a week, and that it was reviewed |
| `life-j-YYYY-MM-DD` | a day of the journal: an ordinary page |

- A record is kept as it was read and only changed fields are written (`LifeRecord`): what another version added
  comes back out as it was, at every level.
- The journal is bag `life-bag` › book `life-journal` › a section a year › a page a day, in the page editor. That bag
  is never shown as a second one, and cannot be moved, renamed or deleted.
- Habit months are exported as PDF or CSV and also stay in the app.
- A changed habit schedule counts from today; days before keep the one they had (`past`).

## The first version's records
`LifeMove` turns them over once (`life-settings`, `life-day-…`, `life-calendar`, `life-habits`, `life-log-…`,
`life-goals`, `life-journal-…`). With a server that waits until everything there arrived once since the app started,
else a day of the PC would look missing and be written over; until then the old records are shown and cannot be
changed. New ids come from the old ones and the old records are marked (`moved`) last, so a move that was cut short
can run again. Nothing old is deleted. A journal day waits for the files of its photos.
