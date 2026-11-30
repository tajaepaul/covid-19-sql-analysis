# COVID-19 Case Trends and Reporting Reliability

This SQLite project compares reported COVID-19 case trends in New York,
New Jersey, and Pennsylvania. I examined when each state peaked, how
population size affected the comparison, and whether two published data
snapshots produced the same January 2022 peaks.

## Key findings

| State | January 2022 peak | 7-day average cases per day | Cases per day per 100,000 |
|---|---|---:|---:|
| New York | January 9 | 74,181.71 | 367.21 |
| New Jersey | January 10 | 31,699.14 | 341.25 |
| Pennsylvania | January 12 | 28,677.43 | 220.55 |

- New York reported 2.34 times as many cases per day as New Jersey at
  their respective peaks, but its population-adjusted rate was about
  8% higher.
- Raising the threshold from 1,000 to 5,000 average daily cases shortened
  the periods containing the January peaks. The peak dates stayed the same.
- Both snapshots had all 31 January dates for each state and produced
  identical January peak dates and 7-day averages.

## SQL methods

I used `LAG()` to calculate daily changes from cumulative totals,
window functions to calculate trailing 7-day averages, `ROW_NUMBER()`
to rank peaks, and gaps-and-islands logic to group consecutive dates
above a reporting threshold. I also audited decreases in cumulative
counts and joined snapshots by state and date to check for revisions.

## Run the analysis

1. In DB Browser for SQLite, import the later CSV as `us-states` and
   the February 15, 2022 CSV as `us-states_early`.
2. Open `covid_analysis.sql` in Execute SQL. If the script contains a
   setup section, run it first.
3. Run Query 10 to reproduce `january_peak_comparison.csv`.

## Data sources

- [New York Times state-level COVID-19 data](https://github.com/nytimes/covid-19-data/blob/9cf2d80/us-states.csv)
- [February 15, 2022 snapshot](https://github.com/nytimes/covid-19-data/blob/7fd5e55/us-states.csv)
- [2020 U.S. Census resident populations](https://www2.census.gov/programs-surveys/decennial/2020/data/apportionment/apportionment-2020-table02.pdf)
