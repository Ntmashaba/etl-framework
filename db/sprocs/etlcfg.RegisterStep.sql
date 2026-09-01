/* Registers one step in a process's vocabulary. Idempotent.

   There is no @Sequence parameter and there never will be. The order in
   which steps run is authored in the ADF pipeline or SSIS package, not here. */
CREATE OR ALTER PROCEDURE etlcfg.RegisterStep
    @ProcessCode            NVARCHAR(100),
    @StepCode               NVARCHAR(100),
    @StepName               NVARCHAR(200),
    @Description            NVARCHAR(1000) = NULL,
    @MaxAttempts            INT            = 1,
    @IsRetryable            BIT            = 1,
    @BackoffSeconds         INT            = 0,
    @OrphanThresholdSeconds INT            = 3600,
    @IsActive               BIT            = 1,
    @StepID                 INT            = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @ProcessID INT;
    SELECT @ProcessID = ProcessID FROM etlcfg.Process WHERE ProcessCode = @ProcessCode;

    IF @ProcessID IS NULL
    BEGIN
        DECLARE @Msg NVARCHAR(400) =
            CONCAT(N'Cannot register step ''', @StepCode, N''': process ''', @ProcessCode,
                   N''' does not exist. Call etlcfg.RegisterProcess first.');
        THROW 50012, @Msg, 1;
    END

    UPDATE etlcfg.Step
    SET    StepName               = @StepName,
           Description            = @Description,
           MaxAttempts            = @MaxAttempts,
           IsRetryable            = @IsRetryable,
           BackoffSeconds         = @BackoffSeconds,
           OrphanThresholdSeconds = @OrphanThresholdSeconds,
           IsActive               = @IsActive,
           @StepID                = StepID
    WHERE  ProcessID = @ProcessID AND StepCode = @StepCode;

    IF @StepID IS NULL
    BEGIN
        INSERT INTO etlcfg.Step
            (ProcessID, StepCode, StepName, Description, MaxAttempts,
             IsRetryable, BackoffSeconds, OrphanThresholdSeconds, IsActive)
        VALUES
            (@ProcessID, @StepCode, @StepName, @Description, @MaxAttempts,
             @IsRetryable, @BackoffSeconds, @OrphanThresholdSeconds, @IsActive);

        SET @StepID = CONVERT(INT, SCOPE_IDENTITY());
    END

    RETURN 0;
END
