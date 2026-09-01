/* Opens an arbitrary nested span under a step or another span.
   "Copying a blob to landing" and "recalculating margin" are the same
   shape of row, at different depths. Spans are NOT guarded - they are
   observability only, not units of resumable work. */
CREATE OR ALTER PROCEDURE etl.SpanBegin
    @RunID            UNIQUEIDENTIFIER,
    @ActivityName     NVARCHAR(200),
    @ParentActivityID BIGINT       = NULL,
    @ActivityTypeCode NVARCHAR(50) = N'SPAN',
    @ActivityID       BIGINT       = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @ActivityID = NULL;

    BEGIN TRY
        DECLARE @NodeID UNIQUEIDENTIFIER = etl.CurrentNodeID();

        IF NOT EXISTS (SELECT 1 FROM etlcfg.ActivityType WHERE ActivityTypeCode = @ActivityTypeCode)
            SET @ActivityTypeCode = N'SPAN';

        INSERT INTO etl.Activity
            (NodeID, RunID, ParentActivityID, StepID, ActivityTypeCode,
             ActivityName, AttemptNo, StartedAtUtc, Status)
        VALUES
            (@NodeID, @RunID, @ParentActivityID, NULL, @ActivityTypeCode,
             @ActivityName, 1, SYSUTCDATETIME(), N'Started');

        SET @ActivityID = CONVERT(BIGINT, SCOPE_IDENTITY());
        RETURN 0;
    END TRY
    BEGIN CATCH
        BEGIN TRY
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.SpanBegin', ERROR_NUMBER(), ERROR_MESSAGE(),
                    CONCAT(N'RunID=', CONVERT(NVARCHAR(50), @RunID), N'; Name=', @ActivityName));
        END TRY
        BEGIN CATCH
        END CATCH
        RETURN 0;
    END CATCH
END
