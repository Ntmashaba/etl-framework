/* Every step attempt, enriched. The grain is one row per attempt, which is
   what you want for retry analysis - a step that succeeded on attempt three
   shows all three rows. */
CREATE OR ALTER VIEW etl.vStepAttempt
AS
SELECT
    a.ActivityID,
    a.NodeID,
    a.RunID,
    a.StepID,
    s.StepCode,
    s.StepName,
    p.ProcessID,
    p.ProcessCode,
    p.ProcessName,
    a.AttemptNo,
    a.Status,
    a.StartedAtUtc,
    a.EndedAtUtc,
    DATEDIFF(SECOND, a.StartedAtUtc, ISNULL(a.EndedAtUtc, SYSUTCDATETIME())) AS DurationSeconds,
    CAST(CASE WHEN a.Status = N'Started'    THEN 1 ELSE 0 END AS BIT) AS IsLive,
    CAST(CASE WHEN a.Status = N'Succeeded'  THEN 1 ELSE 0 END AS BIT) AS IsSuccess,
    CAST(CASE WHEN a.Status IN (N'Failed', N'Abandoned') THEN 1 ELSE 0 END AS BIT) AS IsFailure,
    CAST(CASE WHEN a.AttemptNo > 1          THEN 1 ELSE 0 END AS BIT) AS IsRetry,
    s.MaxAttempts,
    s.IsRetryable,
    a.Message,
    a.DetailJson,
    CAST(a.StartedAtUtc AS DATE) AS StartedDate
FROM etl.Activity AS a
JOIN etlcfg.Step   AS s ON s.StepID    = a.StepID
JOIN etlcfg.Process AS p ON p.ProcessID = s.ProcessID
WHERE a.StepID IS NOT NULL;
