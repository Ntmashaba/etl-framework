/* Closes a run. If @Outcome is omitted it is derived: any step that has
   not succeeded means the run did not succeed. */
CREATE OR ALTER PROCEDURE etl.RunEnd
    @RunID   UNIQUEIDENTIFIER,
    @Outcome NVARCHAR(20)   = NULL,     -- Succeeded | Failed | Abandoned
    @Message NVARCHAR(2000) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
        DECLARE @NodeID UNIQUEIDENTIFIER = etl.CurrentNodeID();

        IF @Outcome IS NULL
        BEGIN
            SET @Outcome = CASE
                WHEN EXISTS (SELECT 1 FROM etl.Activity
                             WHERE NodeID = @NodeID AND RunID = @RunID
                               AND StepID IS NOT NULL
                               AND Status IN (N'Failed', N'Abandoned')
                               AND NOT EXISTS (SELECT 1 FROM etl.Activity AS ok
                                               WHERE ok.NodeID = @NodeID AND ok.RunID = @RunID
                                                 AND ok.StepID = etl.Activity.StepID
                                                 AND ok.Status = N'Succeeded'))
                THEN N'Failed' ELSE N'Succeeded' END;
        END

        IF @Outcome NOT IN (N'Succeeded', N'Failed', N'Abandoned')
            SET @Outcome = N'Failed';

        UPDATE etl.Run
        SET    EndedAtUtc = SYSUTCDATETIME(),
               Outcome    = @Outcome,
               Message    = @Message
        WHERE  NodeID  = @NodeID
          AND  RunID   = @RunID
          AND  Outcome = N'Started';

        RETURN 0;
    END TRY
    BEGIN CATCH
        BEGIN TRY
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.RunEnd', ERROR_NUMBER(), ERROR_MESSAGE(),
                    CONCAT(N'RunID=', CONVERT(NVARCHAR(50), @RunID)));
        END TRY
        BEGIN CATCH
        END CATCH
        RETURN 0;
    END CATCH
END
