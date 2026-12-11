-- ============================================================================
-- Q12  What is actually costing us berth time?
--
-- Business question: minutes lost to each class of incident, its share of all
-- recorded delay, and the average length of one occurrence. This is the
-- ranking that decides where the operations team spends next quarter.
--
-- Techniques: aggregate on a computed interval, ratio-to-total window,
-- FILTER on open vs closed incidents.
-- ============================================================================
WITH incident_minutes AS (
    SELECT incident_type,
           severity,
           count(*)                                                                       AS occurrences,
           sum(EXTRACT(epoch FROM (ended_at - started_at)) / 60.0)                        AS delay_minutes
      FROM incidents
     WHERE ended_at IS NOT NULL
     GROUP BY incident_type, severity
), rolled AS (
    SELECT incident_type,
           sum(occurrences)                                            AS occurrences,
           round(sum(delay_minutes)::numeric, 0)                       AS total_delay_minutes,
           round((sum(delay_minutes) / sum(occurrences))::numeric, 1)  AS avg_minutes_per_incident,
           count(*) FILTER (WHERE severity = 'high')                   AS high_severity_kinds
      FROM incident_minutes
     GROUP BY incident_type
)
SELECT incident_type,
       occurrences,
       total_delay_minutes,
       avg_minutes_per_incident,
       round(100.0 * total_delay_minutes / sum(total_delay_minutes) OVER (), 1) AS pct_of_all_delay,
       rank() OVER (ORDER BY total_delay_minutes DESC)                          AS delay_rank
  FROM rolled
 ORDER BY total_delay_minutes DESC;
