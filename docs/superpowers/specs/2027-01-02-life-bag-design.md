# Life bag — design (phases 1 and 2)

Source: "SHIORI — Life Management & Planning Bag" specification 1.0 (2 January 2027).

## This delivery
The fixed Life bag, its six books, the dashboard and the Daily Planner. Calendar, Habits, Goals,
Memories and the weekly review follow in later deliveries and show "Coming next" until then.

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
- Weather is left out until a provider is chosen.
