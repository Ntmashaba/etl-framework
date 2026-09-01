/* Per-step reliability. Shows which steps are flaky (high retry rate but
   eventually succeed) versus which are genuinely broken. */
CREATE OR ALTER VIEW etl.vStepHealth
AS
SELECT
    a.NodeID,
    a.ProcessCode,
    a.StepCode,
    a.StepName,
    a.StartedDate,
    COUNT(*)                              AS Attempts,
    COUNT(DISTINCT a.RunID)               AS RunsTouched,
    SUM(CONVERT(INT, a.IsSuccess))        AS Succeeded,
    SUM(CONVERT(INT, a.IsFailure))        AS Failed,
    SUM(CONVERT(INT, a.IsRetry))          AS Retries,
    CAST(100.0 * SUM(CONVERT(INT, a.IsFailure)) / NULLIF(COUNT(*), 0) AS DECIMAL(5,2)) AS FailureRatePct,
    CAST(100.0 * SUM(CONVERT(INT, a.IsRetry))   / NULLIF(COUNT(*), 0) AS DECIMAL(5,2)) AS RetryRatePct,
    AVG(CASE WHEN a.IsLive = 0 THEN a.DurationSeconds END) AS AvgDurationSeconds,
    MAX(CASE WHEN a.IsLive = 0 THEN a.DurationSeconds END) AS MaxDurationSeconds
FROM etl.vStepAttempt AS a
GROUP BY a.NodeID, a.ProcessCode, a.StepCode, a.StepName, a.StartedDate;
