/* Opens a run. Idempotent on @RunID: called twice with the same ID it
   adopts the existing run rather than creating a second one. This matters
   because ADF retrying the first activity of a pipeline must not mint a
   second run. */
CREATE OR ALTER PROCEDURE etl.RunStart
    @ProcessCode        NVARCHAR(100),
    @OrchestratorType   NVARCHAR(50)     = N'MANUAL',
    @OrchestratorRunRef NVARCHAR(200)    = NULL,
    @TriggeredBy        NVARCHAR(128)    = NULL,
    @ContextJson        NVARCHAR(MAX)    = NULL,
    @ParentRunID        UNIQUEIDENTIFIER = NULL,
    @IsOrigin           BIT              = 1,
    @RunID              UNIQUEIDENTIFIER = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF @RunID IS NULL
        SET @RunID = NEWID();

    BEGIN TRY
        DECLARE @NodeID UNIQUEIDENTIFIER = etl.CurrentNodeID();

        /* Already open on this node - adopt it. */
        IF EXISTS (SELECT 1 FROM etl.Run WHERE NodeID = @NodeID AND RunID = @RunID)
            RETURN 0;

        DECLARE @ProcessID INT;
        SELECT @ProcessID = p.ProcessID
        FROM   etlcfg.Process AS p
        WHERE  p.ProcessCode = @ProcessCode AND p.IsActive = 1;

        /* Same reasoning as an unregistered step code: this is a
           development-time error and must fail loudly. */
        IF @ProcessID IS NULL
        BEGIN
            DECLARE @Msg NVARCHAR(400) =
                CONCAT(N'Process code ''', @ProcessCode, N''' is not registered or is inactive.');
            THROW 50011, @Msg, 1;
        END

        DECLARE @FwVersion NVARCHAR(20), @CtVersion NVARCHAR(20);
        SELECT TOP (1) @FwVersion = FrameworkVersion, @CtVersion = ContractVersion
        FROM   etlcfg.InstallHistory
        ORDER  BY InstallID DESC;

        INSERT INTO etl.Run
            (NodeID, RunID, ProcessID, ParentRunID, IsOrigin, OrchestratorType,
             OrchestratorRunRef, TriggeredBy, StartedAtUtc, Outcome, ContextJson,
             FrameworkVersion, ContractVersion)
        VALUES
            (@NodeID, @RunID, @ProcessID, @ParentRunID, @IsOrigin, @OrchestratorType,
             @OrchestratorRunRef, ISNULL(@TriggeredBy, SUSER_SNAME()), SYSUTCDATETIME(),
             N'Started', CASE WHEN ISJSON(@ContextJson) = 1 THEN @ContextJson ELSE NULL END,
             @FwVersion, @CtVersion);

        RETURN 0;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() = 50011
            THROW;

        BEGIN TRY
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.RunStart', ERROR_NUMBER(), ERROR_MESSAGE(),
                    CONCAT(N'ProcessCode=', @ProcessCode, N'; RunID=', CONVERT(NVARCHAR(50), @RunID)));
        END TRY
        BEGIN CATCH
        END CATCH
        RETURN 0;
    END CATCH
END
