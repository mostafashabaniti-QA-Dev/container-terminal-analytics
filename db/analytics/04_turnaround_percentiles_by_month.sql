-- ============================================================================
-- Q04  Is the port getting faster at turning ships around?
--
-- Business question: median and 90th-percentile turnaround per month. The
-- mean alone hides the tail, and the tail is what the carriers complain
-- about, so the query reports both.
--
-- Techniques: ordered-set aggregates (percentile_cont), date_trunc grouping,
-- FILTER on aggregate input.
-- ============================================================================
SELECT date_trunc('month', ata)::date                                              AS month,
       count(*)                                                                    AS completed_calls,
       round(percentile_cont(0.5) WITHIN GROUP (
                 ORDER BY EXTRACT(epoch FROM (atd - ata)) / 3600.0)::numeric, 2)   AS median_turnaround_h,
       round(percentile_cont(0.9) WITHIN GROUP (
                 ORDER BY EXTRACT(epoch FROM (atd - ata)) / 3600.0)::numeric, 2)   AS p90_turnaround_h,
       round(avg(EXTRACT(epoch FROM (atd - ata)) / 3600.0)::numeric, 2)            AS avg_turnaround_h,
       round(avg(EXTRACT(epoch FROM (ata - eta)) / 60.0)::numeric, 1)              AS avg_arrival_delay_min,
       count(*) FILTER (WHERE ata > eta + interval '6 hours')                       AS calls_over_6h_late
  FROM vessel_visits
 WHERE status = 'completed'
 GROUP BY 1
 ORDER BY 1;
