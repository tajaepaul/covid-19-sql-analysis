-- COVID-19 Case Trends and Reporting Reliability
-- SQLite | New York, New Jersey, and Pennsylvania
-- Earlier NYT snapshot: February 15, 2022, commit 7fd5e55

-- SETUP
-- Run this section first each time you reopen the database.

-- Combine both snapshots and label each version.
CREATE TEMP VIEW IF NOT EXISTS covid_snapshots AS
SELECT 'later' AS snapshot, state, "date" AS report_date,
       cases AS cumulative_cases
FROM "us-states"
WHERE state IN ('New York', 'New Jersey', 'Pennsylvania')
UNION ALL
SELECT 'early', state, "date", cases
FROM "us-states_early"
WHERE state IN ('New York', 'New Jersey', 'Pennsylvania');

-- Find the prior report for the same state and snapshot.
CREATE TEMP VIEW IF NOT EXISTS covid_daily_changes AS
WITH previous_reports AS (
    SELECT *,
           LAG(report_date) OVER history AS previous_date,
           LAG(cumulative_cases) OVER history AS previous_cases
    FROM covid_snapshots
    WINDOW history AS (
        PARTITION BY snapshot, state ORDER BY report_date
    )
),
report_intervals AS (
    SELECT *,
           CAST(julianday(report_date) - julianday(previous_date) AS INTEGER)
               AS days_between_reports
    FROM previous_reports
)
SELECT *,
       cumulative_cases - previous_cases AS change_since_previous_report,
       CASE WHEN days_between_reports = 1
            THEN cumulative_cases - previous_cases
       END AS daily_case_change
FROM report_intervals;

-- Calculate a trailing average and count the valid daily changes.
CREATE TEMP VIEW IF NOT EXISTS covid_rolling_cases AS
SELECT *,
       COUNT(daily_case_change) OVER trailing_week AS valid_days,
       AVG(daily_case_change) OVER trailing_week AS rolling_average
FROM covid_daily_changes
WINDOW trailing_week AS (
    PARTITION BY snapshot, state
    ORDER BY report_date
    ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
);

-- Compare both cutoffs using the same period definition.
CREATE TEMP VIEW IF NOT EXISTS covid_high_case_periods AS
WITH thresholds(cutoff) AS (
    VALUES (1000), (5000)
),
qualifying_days AS (
    SELECT state, cutoff, report_date, rolling_average,
           -- Consecutive qualifying dates share the same group key.
           julianday(report_date) - ROW_NUMBER() OVER (
               PARTITION BY state, cutoff ORDER BY report_date
           ) AS period_key
    FROM covid_rolling_cases
    CROSS JOIN thresholds
    WHERE snapshot = 'later'
      AND valid_days = 7
      AND rolling_average >= cutoff
      AND report_date BETWEEN '2020-03-06' AND '2023-03-23'
),
ranked_days AS (
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY state, cutoff, period_key
               ORDER BY rolling_average DESC, report_date
           ) AS peak_rank
    FROM qualifying_days
)
SELECT state, cutoff,
       MIN(report_date) AS period_start,
       MAX(report_date) AS period_end,
       COUNT(*) AS consecutive_days,
       MAX(CASE WHEN peak_rank = 1 THEN report_date END) AS peak_date,
       ROUND(MAX(rolling_average), 2) AS peak_avg_daily_cases_7d
FROM ranked_days
GROUP BY state, cutoff, period_key
HAVING COUNT(*) >= 14;


-- QUERY 1 | Verify the import and date coverage.
SELECT state,
       COUNT(*) AS rows_loaded,
       MIN(report_date) AS first_date,
       MAX(report_date) AS last_date
FROM covid_snapshots
WHERE snapshot = 'later'
GROUP BY state
ORDER BY state;


-- QUERY 2 | Preview daily changes in reported cases.
-- The first report and changes across date gaps have no daily value.
SELECT state, report_date, cumulative_cases, previous_cases,
       days_between_reports AS days_since_previous_report,
       daily_case_change
FROM covid_daily_changes
WHERE snapshot = 'later'
  AND report_date >= '2020-03-06'
ORDER BY report_date, state
LIMIT 30;


-- QUERY 3 | Preview the trailing seven-day average.
-- Display an average only when all seven daily changes are available.
SELECT state, report_date, daily_case_change, valid_days,
       CASE WHEN valid_days = 7 THEN ROUND(rolling_average, 2) END
           AS avg_daily_cases_7d
FROM covid_rolling_cases
WHERE snapshot = 'later'
  AND report_date BETWEEN '2020-03-06' AND '2020-03-20'
ORDER BY report_date, state;


-- QUERY 4 | Find each state's highest seven-day average.
-- Rank the unrounded averages and choose the earlier date if tied.
WITH ranked_peaks AS (
    SELECT state, report_date, rolling_average,
           ROW_NUMBER() OVER (
               PARTITION BY state
               ORDER BY rolling_average DESC, report_date
           ) AS peak_rank
    FROM covid_rolling_cases
    WHERE snapshot = 'later'
      AND valid_days = 7
      AND report_date BETWEEN '2020-03-06' AND '2023-03-23'
)
SELECT state,
       report_date AS peak_date,
       ROUND(rolling_average, 2) AS peak_avg_daily_cases_7d
FROM ranked_peaks
WHERE peak_rank = 1
ORDER BY peak_date, state;


-- QUERY 5 | Find periods with at least 14 days averaging 1,000+ cases.
SELECT state, period_start, period_end, consecutive_days,
       peak_date, peak_avg_daily_cases_7d
FROM covid_high_case_periods
WHERE cutoff = 1000
ORDER BY period_start, state;


-- QUERY 6 | Repeat with a 5,000-case cutoff.
-- Compare the period boundaries and peak dates with Query 5.
SELECT state, period_start, period_end, consecutive_days,
       peak_date, peak_avg_daily_cases_7d
FROM covid_high_case_periods
WHERE cutoff = 5000
ORDER BY period_start, state;


-- QUERY 7 | Compare peak reported cases per 100,000 residents.
-- Use fixed state populations from the 2020 Census.
WITH state_population(state, population) AS (
    VALUES ('New York', 20201249),
           ('New Jersey', 9288994),
           ('Pennsylvania', 13002700)
),
case_rates AS (
    SELECT r.state, r.report_date, r.rolling_average,
           100000.0 * r.rolling_average / p.population AS cases_per_100k
    FROM covid_rolling_cases AS r
    JOIN state_population AS p ON p.state = r.state
    WHERE r.snapshot = 'later'
      AND r.valid_days = 7
      AND r.report_date BETWEEN '2020-03-06' AND '2023-03-23'
),
ranked_peaks AS (
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY state
               ORDER BY cases_per_100k DESC, report_date
           ) AS peak_rank
    FROM case_rates
)
SELECT state,
       report_date AS peak_date,
       ROUND(rolling_average, 2) AS avg_daily_cases_7d,
       ROUND(cases_per_100k, 2) AS avg_daily_cases_per_100k_7d
FROM ranked_peaks
WHERE peak_rank = 1
ORDER BY cases_per_100k DESC;


-- QUERY 8 | Audit reporting gaps and cumulative decreases.
-- A decrease flags a possible reporting correction.
SELECT state, previous_date, report_date, days_between_reports,
       previous_cases, cumulative_cases, change_since_previous_report,
       CASE WHEN days_between_reports > 1 THEN 1 ELSE 0 END AS has_date_gap,
       CASE WHEN change_since_previous_report < 0 THEN 1 ELSE 0 END
           AS has_cumulative_decrease
FROM covid_daily_changes
WHERE snapshot = 'later'
  AND (days_between_reports > 1 OR change_since_previous_report < 0)
ORDER BY report_date, state;


-- QUERY 9 | Find changed totals for the same state and date.
-- An empty result is expected if all comparable totals match.
SELECT early.state, early.report_date,
       early.cumulative_cases AS earlier_cases,
       later.cumulative_cases AS later_cases,
       later.cumulative_cases - early.cumulative_cases AS case_revision
FROM covid_snapshots AS early
JOIN covid_snapshots AS later
    ON later.state = early.state
   AND later.report_date = early.report_date
WHERE early.snapshot = 'early'
  AND later.snapshot = 'later'
  AND early.cumulative_cases <> later.cumulative_cases
ORDER BY ABS(later.cumulative_cases - early.cumulative_cases) DESC,
         early.state, early.report_date;


-- QUERY 10 | Check January coverage and compare peak dates and averages.
-- The rolling averages already include the December lookback.
WITH january_coverage AS (
    SELECT early.state, COUNT(*) AS matched_january_dates
    FROM covid_snapshots AS early
    JOIN covid_snapshots AS later
        ON later.state = early.state
       AND later.report_date = early.report_date
    WHERE early.snapshot = 'early'
      AND later.snapshot = 'later'
      AND early.report_date BETWEEN '2022-01-01' AND '2022-01-31'
      AND early.cumulative_cases IS NOT NULL
      AND later.cumulative_cases IS NOT NULL
    GROUP BY early.state
),
ranked_peaks AS (
    SELECT snapshot, state, report_date, rolling_average,
           ROW_NUMBER() OVER (
               PARTITION BY snapshot, state
               ORDER BY rolling_average DESC, report_date
           ) AS peak_rank
    FROM covid_rolling_cases
    WHERE valid_days = 7
      AND report_date BETWEEN '2022-01-01' AND '2022-01-31'
)
SELECT coverage.state, coverage.matched_january_dates,
       early.report_date AS early_peak_date,
       later.report_date AS later_peak_date,
       ROUND(early.rolling_average, 2) AS early_peak_avg_7d,
       ROUND(later.rolling_average, 2) AS later_peak_avg_7d
FROM january_coverage AS coverage
LEFT JOIN ranked_peaks AS early
    ON early.state = coverage.state
   AND early.snapshot = 'early'
   AND early.peak_rank = 1
LEFT JOIN ranked_peaks AS later
    ON later.state = coverage.state
   AND later.snapshot = 'later'
   AND later.peak_rank = 1
ORDER BY later_peak_date, coverage.state;