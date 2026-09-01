/* Point-in-time fact within an activity. Never fails the caller (R2). */
CREATE OR ALTER PROCEDURE etl.LogEvent
    @ActivityID BIGINT,
    @Severity   NVARCHAR(20),           -- Debug | Info | Warning | Error
    @Message    NVARCHAR(4000),
    @EventCode  NVARCHAR(100) = NULL,
    @DetailJson NVARCHAR(MAX) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @ActivityID IS NULL OR @Message IS NULL
        RETURN 0;

    BEGIN TRY
        IF @Severity NOT IN (N'Debug', N'Info', N'Warning', N'Error')
            SET @Severity = N'Info';

        INSERT INTO etl.ActivityEvent (ActivityID, Severity, EventCode, Message, DetailJson)
        VALUES (@ActivityID, @Severity, @EventCode, @Message,
                CASE WHEN ISJSON(@DetailJson) = 1 THEN @DetailJson ELSE NULL END);

        RETURN 0;
    END TRY
    BEGIN CATCH
        BEGIN TRY
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.LogEvent', ERROR_NUMBER(), ERROR_MESSAGE(), CONCAT(N'ActivityID=', @ActivityID));
        END TRY
        BEGIN CATCH
        END CATCH
        RETURN 0;
    END CATCH
END
