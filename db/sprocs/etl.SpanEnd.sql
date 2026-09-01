CREATE OR ALTER PROCEDURE etl.SpanEnd
    @ActivityID BIGINT,
    @Outcome    NVARCHAR(20)   = N'Succeeded',
    @Message    NVARCHAR(2000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC etl.StepEnd @ActivityID = @ActivityID, @Outcome = @Outcome, @Message = @Message;
    RETURN 0;
END
