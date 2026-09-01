/* ==================================================================
   The primary fact for the admin and audit report.

   Built off etl.Run, which contains EVERY run - including ones that died
   before doing anything at all. Building the report off failures or
   activities instead would make the worst failures invisible.
   ================================================================== */
CREATE OR ALTER VIEW etl.vRun
AS
SELECT
    r.NodeID,
    r.RunID,
    r.RunSeq,
    r.ParentRunID,
    r.IsOrigin,
    p.ProcessID,
    p.ProcessCode,
    p.ProcessName,
    r.OrchestratorType,
    r.OrchestratorRunRef,
    r.TriggeredBy,
    r.StartedAtUtc,
    r.EndedAtUtc,
    CAST(r.StartedAtUtc AS DATE) AS StartedDate,
    r.Outcome,
    r.Message,
    DATEDIFF(SECOND, r.StartedAtUtc, ISNULL(r.EndedAtUtc, SYSUTCDATETIME())) AS DurationSeconds,
    CAST(CASE WHEN r.Outcome = N'Started'   THEN 1 ELSE 0 END AS BIT) AS IsInFlight,
    CAST(CASE WHEN r.Outcome = N'Succeeded' THEN 1 ELSE 0 END AS BIT) AS IsSuccess,
    CAST(CASE WHEN r.Outcome IN (N'Failed', N'Abandoned') THEN 1 ELSE 0 END AS BIT) AS IsFailure,
    ISNULL(agg.StepsAttempted, 0) AS StepsAttempted,
    ISNULL(agg.StepsSucceeded, 0) AS StepsSucceeded,
    ISNULL(agg.StepsFailed,    0) AS StepsFailed,
    ISNULL(agg.TotalAttempts,  0) AS TotalAttempts,
    ISNULL(agg.RetryAttempts,  0) AS RetryAttempts,
    ISNULL(agg.LiveAttempts,   0) AS LiveAttempts,
    agg.LastActivityAtUtc,
    DATEDIFF(MINUTE, ISNULL(agg.LastActivityAtUtc, r.StartedAtUtc), SYSUTCDATETIME()) AS MinutesSinceActivity,
    cfg.StepsRegistered,
    r.ContextJson,
    r.FrameworkVersion,
    r.ContractVersion
FROM etl.Run AS r
JOIN etlcfg.Process AS p ON p.ProcessID = r.ProcessID
OUTER APPLY (
    SELECT
        COUNT(DISTINCT a.StepID)                                                     AS StepsAttempted,
        COUNT(DISTINCT CASE WHEN a.Status = N'Succeeded' THEN a.StepID END)          AS StepsSucceeded,
        COUNT(DISTINCT CASE WHEN a.Status IN (N'Failed', N'Abandoned') THEN a.StepID END) AS StepsFailed,
        COUNT(*)                                                                     AS TotalAttempts,
        SUM(CASE WHEN a.AttemptNo > 1  THEN 1 ELSE 0 END)                            AS RetryAttempts,
        SUM(CASE WHEN a.Status = N'Started' THEN 1 ELSE 0 END)                       AS LiveAttempts,
        MAX(ISNULL(a.EndedAtUtc, a.StartedAtUtc))                                    AS LastActivityAtUtc
    FROM etl.Activity AS a
    WHERE a.NodeID = r.NodeID AND a.RunID = r.RunID AND a.StepID IS NOT NULL
) AS agg
OUTER APPLY (
    SELECT COUNT(*) AS StepsRegistered
    FROM etlcfg.Step AS s
    WHERE s.ProcessID = r.ProcessID AND s.IsActive = 1
) AS cfg;
