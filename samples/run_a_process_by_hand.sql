/* ==================================================================
   SAMPLE: running a process by hand.

   This is exactly what an ADF pipeline or SSIS package does - a flat
   chain of proc calls with no branching and no state inspection.

   Run it twice. The second run does nothing but log skips, in
   milliseconds. That is the whole resume story: there is no resume mode.
   ================================================================== */

DECLARE @RunID UNIQUEIDENTIFIER;

EXEC etl.RunStart
     @ProcessCode      = N'FRAMEWORK_SELFTEST',
     @OrchestratorType = N'MANUAL',
     @TriggeredBy      = N'ad-hoc',
     @RunID            = @RunID OUTPUT;

SELECT @RunID AS RunID;

EXEC etl.SelfTest_StepA @RunID = @RunID;
EXEC etl.SelfTest_StepB @RunID = @RunID;
EXEC etl.SelfTest_StepC @RunID = @RunID;

EXEC etl.RunEnd @RunID = @RunID;

/* Where did it get to, and what would happen on a re-run? */
SELECT StepCode, LatestAttemptNo, AttemptCount, Status, NextAction, DurationSeconds
FROM   etl.vStepCurrent
WHERE  RunID = @RunID
ORDER  BY StartedAtUtc;

SELECT ProcessCode, Outcome, DurationSeconds, StepsSucceeded, StepsFailed, TotalAttempts
FROM   etl.vRun
WHERE  RunID = @RunID;
