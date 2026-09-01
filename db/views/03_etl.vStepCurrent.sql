/* Latest attempt per run + step, with the attempt count alongside.
   This is the "where did the run get to" view: join it to vRun and you can
   see exactly which step a resume would restart at. */
CREATE OR ALTER VIEW etl.vStepCurrent
AS
SELECT
    x.ActivityID,
    x.NodeID,
    x.RunID,
    x.StepID,
    x.StepCode,
    x.StepName,
    x.ProcessCode,
    x.AttemptNo         AS LatestAttemptNo,
    x.AttemptCount,
    x.FailedAttempts,
    x.Status,
    x.StartedAtUtc,
    x.EndedAtUtc,
    x.DurationSeconds,
    x.Message,
    x.MaxAttempts,
    x.IsRetryable,
    /* What etl.StepBegin would decide right now, without calling it. */
    CASE
        WHEN x.Status = N'Succeeded'                              THEN N'Skip'
        WHEN x.Status = N'Started'                                THEN N'Blocked'
        WHEN x.FailedAttempts >= x.MaxAttempts                    THEN N'Exhausted'
        WHEN x.IsRetryable = 0 AND x.FailedAttempts > 0           THEN N'Exhausted'
        ELSE N'Run'
    END AS NextAction
FROM (
    SELECT
        v.*,
        ROW_NUMBER() OVER (PARTITION BY v.NodeID, v.RunID, v.StepID ORDER BY v.AttemptNo DESC) AS rn,
        COUNT(*)     OVER (PARTITION BY v.NodeID, v.RunID, v.StepID) AS AttemptCount,
        SUM(CONVERT(INT, v.IsFailure))
                     OVER (PARTITION BY v.NodeID, v.RunID, v.StepID) AS FailedAttempts
    FROM etl.vStepAttempt AS v
) AS x
WHERE x.rn = 1;
