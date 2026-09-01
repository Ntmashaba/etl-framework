/* ==================================================================
   THE GUARD.

   These two filtered indexes are the whole concurrency and idempotency
   story, enforced by the engine rather than by procedural checking.

   Two simultaneous executions of the same step both read "not yet
   succeeded", both try to insert a Started row, and exactly one wins.
   The check and the claim are the same operation, so there is no window
   between looking and claiming.

   Do not replace these with application-level checks.
   ================================================================== */

/* At most one LIVE attempt per step per run. */
CREATE UNIQUE INDEX UX_Activity_LiveStep
    ON etl.Activity (NodeID, RunID, StepID)
    WHERE Status = N'Started' AND StepID IS NOT NULL;
GO

/* A step can SUCCEED at most once per run. */
CREATE UNIQUE INDEX UX_Activity_SucceededStep
    ON etl.Activity (NodeID, RunID, StepID)
    WHERE Status = N'Succeeded' AND StepID IS NOT NULL;
