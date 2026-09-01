/* ==================================================================
   STEP PROCEDURE TEMPLATE

   Copy this file, rename it, change three things:
     1. the procedure name
     2. @StepCode
     3. the BODY block

   Do not edit anything else. If the guard gets copy-pasted and then
   tidied by whoever is in a hurry, six months from now two procs will
   disagree about what "already succeeded" means, and that is a nasty
   bug to find.

   RULES THIS TEMPLATE ENFORCES:
     - Step identity is declared HERE, not passed in, so two orchestrators
       cannot disagree about what a step is called.
     - The body is idempotent and scoped to @RunID. No proc ever writes
       outside its own run scope - that is what makes concurrent runs safe.
     - Logging sits outside any transaction the body opens, because a
       rollback would destroy the evidence of why it rolled back.
     - Transient failures THROW so the orchestrator's retry engages;
       deterministic failures RETURN so it does not waste attempts.
   ================================================================== */

CREATE OR ALTER PROCEDURE <schema>.<ProcedureName>
    @RunID UNIQUEIDENTIFIER,
    @Debug BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @StepCode NVARCHAR(100) = N'<STEP_CODE>';

    DECLARE @ActivityID BIGINT,
            @AttemptNo  INT,
            @Action     NVARCHAR(20);

    EXEC etl.StepBegin
         @RunID      = @RunID,
         @StepCode   = @StepCode,
         @ActivityID = @ActivityID OUTPUT,
         @AttemptNo  = @AttemptNo  OUTPUT,
         @Action     = @Action     OUTPUT;

    /* Skip / Blocked / Exhausted all mean "not my turn". */
    IF @Action <> N'Run'
        RETURN 0;

    BEGIN TRY

        /* ==========================================================
           BODY - the only part you write.

           Must be idempotent. Clear this step's own prior output
           before writing, so a partial write from a killed attempt
           is cleaned up as a side effect rather than needing detection.
           ========================================================== */

        -- DELETE FROM <schema>.<YourOutputTable> WHERE RunID = @RunID;
        --
        -- INSERT INTO <schema>.<YourOutputTable> (RunID, ...)
        -- SELECT @RunID, ...
        -- FROM   <schema>.<YourSourceView>
        -- WHERE  RunID = @RunID;
        --
        -- DECLARE @Rows INT = @@ROWCOUNT;
        -- EXEC etl.LogMetric @ActivityID, N'RowsWritten', @Rows;

        /* ========================================================== */

        EXEC etl.StepEnd @ActivityID, N'Succeeded';
        RETURN 0;

    END TRY
    BEGIN CATCH

        /* Roll back before logging, so the log survives. */
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        DECLARE @ErrNo  INT            = ERROR_NUMBER();
        DECLARE @ErrMsg NVARCHAR(2000) = ERROR_MESSAGE();

        EXEC etl.LogEvent @ActivityID, N'Error', @ErrMsg;
        EXEC etl.StepEnd  @ActivityID, N'Failed', @ErrMsg;

        /* The proc classifies its own error; the orchestrator reacts to
           whether it threw. ADF cannot tell a deadlock from a validation
           failure, so this is the one decision it cannot make for itself. */
        IF etl.IsTransientError(@ErrNo) = 1
            THROW;        -- transient: let ADF / SSIS retry
        ELSE
            RETURN 1;     -- deterministic: branch on status instead

    END CATCH
END
