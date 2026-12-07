# HISTORY

Design decisions that are not derivable from the code or the commit log.

## 2026-12-07: Today day picker detail, workouts

The detail under the ring calendar in the Today day picker shows only the number of workouts for the
selected day (`DailyMetric.exerciseCount`, hidden when 0). A per-day list of sports and durations is
deferred to a separate piece of work.
