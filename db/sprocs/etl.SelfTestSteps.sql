/* Trivial steps used only by etl.RunSelfTest. They do no real work.
   Each one follows the standard template exactly - if the template changes,
   these change with it, which is a useful forcing function. */

CREATE OR ALTER PROCEDURE etl.SelfTest_StepA
    @RunID UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @StepCode NVARCHAR(100) = N'SELFTEST_A';
    DECLARE @ActivityID BIGINT, @AttemptNo INT, @Action NVARCHAR(20);

    EXEC etl.StepBegin @RunID = @RunID, @StepCode = @StepCode,
         @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

    IF @Action <> N'Run' RETURN 0;

    BEGIN TRY
        EXEC etl.LogMetric @ActivityID, N'RowsRead', 100;
        EXEC etl.LogEvent  @ActivityID, N'Info', N'Self-test step A completed.';
        EXEC etl.StepEnd   @ActivityID, N'Succeeded';
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        DECLARE @M NVARCHAR(2000) = ERROR_MESSAGE();
        EXEC etl.StepEnd @ActivityID, N'Failed', @M;
        IF etl.IsTransientError(ERROR_NUMBER()) = 1 THROW; ELSE RETURN 1;
    END CATCH
END
GO

CREATE OR ALTER PROCEDURE etl.SelfTest_StepB
    @RunID UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @StepCode NVARCHAR(100) = N'SELFTEST_B';
    DECLARE @ActivityID BIGINT, @AttemptNo INT, @Action NVARCHAR(20);

    EXEC etl.StepBegin @RunID = @RunID, @StepCode = @StepCode,
         @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

    IF @Action <> N'Run' RETURN 0;

    BEGIN TRY
        EXEC etl.LogMetric @ActivityID, N'RowsWritten', 100;
        EXEC etl.StepEnd   @ActivityID, N'Succeeded';
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        DECLARE @M NVARCHAR(2000) = ERROR_MESSAGE();
        EXEC etl.StepEnd @ActivityID, N'Failed', @M;
        IF etl.IsTransientError(ERROR_NUMBER()) = 1 THROW; ELSE RETURN 1;
    END CATCH
END
GO

/* Fails deterministically every time. MaxAttempts = 2, so the second call
   retries, the third returns Exhausted. Note it does NOT throw - a
   deterministic failure is recorded and returned, leaving the orchestrator
   to branch on status rather than burning its retry policy. */
CREATE OR ALTER PROCEDURE etl.SelfTest_StepC
    @RunID UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @StepCode NVARCHAR(100) = N'SELFTEST_C';
    DECLARE @ActivityID BIGINT, @AttemptNo INT, @Action NVARCHAR(20);

    EXEC etl.StepBegin @RunID = @RunID, @StepCode = @StepCode,
         @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

    IF @Action <> N'Run' RETURN 0;

    BEGIN TRY
        THROW 50100, N'Self-test step C fails deliberately.', 1;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        DECLARE @M NVARCHAR(2000) = ERROR_MESSAGE();
        EXEC etl.LogEvent @ActivityID, N'Error', @M;
        EXEC etl.StepEnd  @ActivityID, N'Failed', @M;
        IF etl.IsTransientError(ERROR_NUMBER()) = 1 THROW; ELSE RETURN 1;
    END CATCH
END
