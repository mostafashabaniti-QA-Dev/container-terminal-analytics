-- ============================================================================
-- Q20  Which ships have a reliability problem, not a bad day?
--
-- Business question: vessels that arrived more than an hour late on three or
-- more consecutive calls. One late call is weather; a streak is a schedule
-- that does not work.
--
-- Techniques: gaps-and-islands. Two row numbers - one over all of a vessel's
-- calls, one over only its late calls - give a constant value inside each
-- streak, which turns the streaks into plain GROUP BY groups.
-- ============================================================================
WITH calls AS (
    SELECT v.vessel_id,
           v.ata,
           (v.ata > v.eta + interval '60 minutes') AS is_late
      FROM vessel_visits v
     WHERE v.ata IS NOT NULL
), numbered AS (
    SELECT vessel_id,
           ata,
           is_late,
           row_number() OVER (PARTITION BY vessel_id ORDER BY ata)
             - row_number() OVER (PARTITION BY vessel_id, is_late ORDER BY ata) AS streak_group
      FROM calls
), streaks AS (
    SELECT vessel_id,
           is_late,
           streak_group,
           count(*)      AS calls_in_streak,
           min(ata)      AS first_call,
           max(ata)      AS last_call
      FROM numbered
     GROUP BY vessel_id, is_late, streak_group
)
SELECT ve.name                                  AS vessel,
       sl.name                                  AS carrier,
       s.calls_in_streak,
       s.first_call::date                       AS streak_started,
       s.last_call::date                        AS streak_ended
  FROM streaks s
  JOIN vessels ve        ON ve.vessel_id = s.vessel_id
  JOIN shipping_lines sl ON sl.line_id   = ve.line_id
 WHERE s.is_late
   AND s.calls_in_streak >= 3
 ORDER BY s.calls_in_streak DESC, ve.name
 LIMIT 25;
