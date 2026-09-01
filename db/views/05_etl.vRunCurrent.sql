/* In-flight runs, with what they are doing right now and whether they look
   stuck. This is the operational "what is happening" view. */
CREATE OR ALTER VIEW etl.vRunCurrent
AS
SELECT
    v.NodeID,
    v.RunID,
    v.ProcessCode,
    v.ProcessName,
    v.OrchestratorType,
    v.OrchestratorRunRef,
    v.TriggeredBy,
    v.StartedAtUtc,
    v.DurationSeconds        AS ElapsedSeconds,
    v.StepsSucceeded,
    v.StepsRegistered,
    v.TotalAttempts,
    v.LiveAttempts,
    v.LastActivityAtUtc,
    v.MinutesSinceActivity,
    live.StepCode            AS CurrentStepCode,
    live.StepName            AS CurrentStepName,
    live.StartedAtUtc        AS CurrentStepStartedAtUtc,
    live.RunningSeconds      AS CurrentStepRunningSeconds,
    live.OrphanThresholdSeconds,
    CASE
        WHEN live.RunningSeconds > live.OrphanThresholdSeconds THEN N'StepOverdue'
        WHEN v.LiveAttempts = 0
             AND v.MinutesSinceActivity > etl.GetSettingInt(N'StalledRunMinutes', 240) THEN N'Stalled'
        WHEN v.LiveAttempts = 0                                THEN N'BetweenSteps'
        ELSE N'Running'
    END AS HealthState
FROM etl.vRun AS v
OUTER APPLY (
    SELECT TOP (1)
        s.StepCode, s.StepName, a.StartedAtUtc, s.OrphanThresholdSeconds,
        DATEDIFF(SECOND, a.StartedAtUtc, SYSUTCDATETIME()) AS RunningSeconds
    FROM etl.Activity AS a
    JOIN etlcfg.Step  AS s ON s.StepID = a.StepID
    WHERE a.NodeID = v.NodeID AND a.RunID = v.RunID AND a.Status = N'Started'
    ORDER BY a.StartedAtUtc DESC
) AS live
WHERE v.Outcome = N'Started';
