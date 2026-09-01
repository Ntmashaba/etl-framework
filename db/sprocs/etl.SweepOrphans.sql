/* ==================================================================
   Not optional.

   A step killed by timeout, node death or cancellation writes nothing
   and sits as 'Started' forever. Without this sweep, UX_Activity_LiveStep
   blocks the retry permanently and the run hangs quietly rather than
   failing - a naive "find the last failure" never fires.

   Abandoned attempts count toward the retry budget.
   ================================================================== */
CREATE OR ALTER PROCEDURE etl.SweepOrphans
    @OlderThanMinutes INT = NULL,   -- NULL = use each step's OrphanThresholdSeconds
    @RowsAbandoned    INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @RowsAbandoned = 0;

    BEGIN TRY
        DECLARE @Now DATETIME2(3) = SYSUTCDATETIME();

        /* Registered steps: per-step patience. A parse step and a six-hour
           recalculation need very different thresholds. */
        UPDATE a
        SET    a.Status     = N'Abandoned',
               a.EndedAtUtc = @Now,
               a.Message    = CONCAT(N'Abandoned by SweepOrphans after ',
                                     DATEDIFF(SECOND, a.StartedAtUtc, @Now), N's with no outcome.')
        FROM   etl.Activity AS a
        JOIN   etlcfg.Step  AS s ON s.StepID = a.StepID
        WHERE  a.Status = N'Started'
          AND  DATEDIFF(SECOND, a.StartedAtUtc, @Now)
               > ISNULL(@OlderThanMinutes * 60, s.OrphanThresholdSeconds);

        SET @RowsAbandoned = @@ROWCOUNT;

        /* Ad-hoc spans: no step config to consult, so use the supplied
           threshold or a conservative default. */
        UPDATE a
        SET    a.Status     = N'Abandoned',
               a.EndedAtUtc = @Now,
               a.Message    = N'Abandoned by SweepOrphans (orphaned span).'
        FROM   etl.Activity AS a
        WHERE  a.Status = N'Started'
          AND  a.StepID IS NULL
          AND  DATEDIFF(SECOND, a.StartedAtUtc, @Now) > ISNULL(@OlderThanMinutes * 60, 86400);

        SET @RowsAbandoned = @RowsAbandoned + @@ROWCOUNT;
        RETURN 0;
    END TRY
    BEGIN CATCH
        INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage)
        VALUES (N'etl.SweepOrphans', ERROR_NUMBER(), ERROR_MESSAGE());
        RETURN 0;
    END CATCH
END
