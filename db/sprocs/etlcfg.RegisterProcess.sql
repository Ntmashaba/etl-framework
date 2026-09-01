/* Registering a process is a design-time act. Idempotent, so it can live
   in source control and be re-run on every deployment. */
CREATE OR ALTER PROCEDURE etlcfg.RegisterProcess
    @ProcessCode      NVARCHAR(100),
    @ProcessName      NVARCHAR(200),
    @Description      NVARCHAR(1000) = NULL,
    @MaxTotalAttempts INT            = 50,
    @IsActive         BIT            = 1,
    @IsFrameworkOwned BIT            = 0,
    @ProcessID        INT            = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE etlcfg.Process
    SET    ProcessName      = @ProcessName,
           Description      = @Description,
           MaxTotalAttempts = @MaxTotalAttempts,
           IsActive         = @IsActive,
           IsFrameworkOwned = @IsFrameworkOwned,
           @ProcessID       = ProcessID
    WHERE  ProcessCode = @ProcessCode;

    IF @ProcessID IS NULL
    BEGIN
        INSERT INTO etlcfg.Process
            (ProcessCode, ProcessName, Description, MaxTotalAttempts, IsActive, IsFrameworkOwned)
        VALUES
            (@ProcessCode, @ProcessName, @Description, @MaxTotalAttempts, @IsActive, @IsFrameworkOwned);

        SET @ProcessID = CONVERT(INT, SCOPE_IDENTITY());
    END

    RETURN 0;
END
