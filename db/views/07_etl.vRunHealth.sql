/* Daily aggregate per process. The top of the admin report: failure rates,
   durations, throughput. */
CREATE OR ALTER VIEW etl.vRunHealth
AS
SELECT
    v.NodeID,
    v.ProcessCode,
    v.ProcessName,
    v.StartedDate,
    COUNT(*)                                        AS RunsStarted,
    SUM(CONVERT(INT, v.IsSuccess))                  AS RunsSucceeded,
    SUM(CASE WHEN v.Outcome = N'Failed'    THEN 1 ELSE 0 END) AS RunsFailed,
    SUM(CASE WHEN v.Outcome = N'Abandoned' THEN 1 ELSE 0 END) AS RunsAbandoned,
    SUM(CONVERT(INT, v.IsInFlight))                 AS RunsInFlight,
    CAST(100.0 * SUM(CONVERT(INT, v.IsSuccess))
         / NULLIF(SUM(CASE WHEN v.IsInFlight = 0 THEN 1 ELSE 0 END), 0) AS DECIMAL(5,2)) AS SuccessRatePct,
    SUM(v.TotalAttempts)                            AS TotalAttempts,
    SUM(v.RetryAttempts)                            AS RetryAttempts,
    AVG(CASE WHEN v.IsInFlight = 0 THEN v.DurationSeconds END) AS AvgDurationSeconds,
    MIN(CASE WHEN v.IsInFlight = 0 THEN v.DurationSeconds END) AS MinDurationSeconds,
    MAX(CASE WHEN v.IsInFlight = 0 THEN v.DurationSeconds END) AS MaxDurationSeconds
FROM etl.vRun AS v
GROUP BY v.NodeID, v.ProcessCode, v.ProcessName, v.StartedDate;
