/* Name/value pair against an activity. Upsert on (ActivityID, MetricCode)
   so a retried step overwrites its own prior metric rather than duplicating. */
CREATE OR ALTER PROCEDURE etl.LogMetric
    @ActivityID  BIGINT,
    @MetricCode  NVARCHAR(100),
    @MetricValue DECIMAL(38,10) = NULL,
    @MetricText  NVARCHAR(400)  = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @ActivityID IS NULL OR @MetricCode IS NULL
        RETURN 0;

    BEGIN TRY
        UPDATE etl.ActivityMetric
        SET    MetricValue = @MetricValue, MetricText = @MetricText, RecordedAtUtc = SYSUTCDATETIME()
        WHERE  ActivityID = @ActivityID AND MetricCode = @MetricCode;

        IF @@ROWCOUNT = 0
            INSERT INTO etl.ActivityMetric (ActivityID, MetricCode, MetricValue, MetricText)
            VALUES (@ActivityID, @MetricCode, @MetricValue, @MetricText);

        RETURN 0;
    END TRY
    BEGIN CATCH
        BEGIN TRY
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.LogMetric', ERROR_NUMBER(), ERROR_MESSAGE(),
                    CONCAT(N'ActivityID=', @ActivityID, N'; Metric=', @MetricCode));
        END TRY
        BEGIN CATCH
        END CATCH
        RETURN 0;
    END CATCH
END
