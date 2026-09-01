/* Closes out the attempt that etl.StepBegin opened.
   Silently tolerates @ActivityID = NULL, which is what the caller holds
   when StepBegin degraded to unlogged execution (R2). */
CREATE OR ALTER PROCEDURE etl.StepEnd
    @ActivityID BIGINT,
    @Outcome    NVARCHAR(20),          -- Succeeded | Failed
    @Message    NVARCHAR(2000) = NULL,
    @DetailJson NVARCHAR(MAX)  = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @ActivityID IS NULL
        RETURN 0;

    BEGIN TRY
        IF @Outcome NOT IN (N'Succeeded', N'Failed', N'Abandoned')
            SET @Outcome = N'Failed';

        UPDATE etl.Activity
        SET    EndedAtUtc = SYSUTCDATETIME(),
               Status     = @Outcome,
               Message    = @Message,
               DetailJson = CASE WHEN ISJSON(@DetailJson) = 1 THEN @DetailJson ELSE NULL END
        WHERE  ActivityID = @ActivityID
          AND  Status     = N'Started';

        RETURN 0;
    END TRY
    BEGIN CATCH
        BEGIN TRY
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.StepEnd', ERROR_NUMBER(), ERROR_MESSAGE(),
                    CONCAT(N'ActivityID=', @ActivityID, N'; Outcome=', @Outcome));
        END TRY
        BEGIN CATCH
        END CATCH
        RETURN 0;
    END CATCH
END
