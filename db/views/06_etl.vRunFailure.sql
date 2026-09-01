/* One row per failed step attempt, with the run context attached.
   This is what an alerting query or a failure email reads from - it answers
   "what broke, in which run, on which attempt, and what did it say". */
CREATE OR ALTER VIEW etl.vRunFailure
AS
SELECT
    a.NodeID,
    a.RunID,
    a.ActivityID,
    r.ProcessCode,
    r.ProcessName,
    r.OrchestratorType,
    r.OrchestratorRunRef,
    r.TriggeredBy,
    r.Outcome            AS RunOutcome,
    a.StepCode,
    a.StepName,
    a.AttemptNo,
    a.MaxAttempts,
    a.IsRetryable,
    a.Status             AS AttemptStatus,
    a.StartedAtUtc,
    a.EndedAtUtc,
    a.DurationSeconds,
    a.Message            AS FailureMessage,
    err.ErrorEventCount,
    err.FirstErrorMessage,
    CAST(a.StartedAtUtc AS DATE) AS StartedDate
FROM etl.vStepAttempt AS a
JOIN etl.vRun AS r ON r.NodeID = a.NodeID AND r.RunID = a.RunID
OUTER APPLY (
    SELECT COUNT(*) AS ErrorEventCount,
           MIN(e.Message) AS FirstErrorMessage
    FROM etl.ActivityEvent AS e
    WHERE e.ActivityID = a.ActivityID AND e.Severity = N'Error'
) AS err
WHERE a.Status IN (N'Failed', N'Abandoned');
