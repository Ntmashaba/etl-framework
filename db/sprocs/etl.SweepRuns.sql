/* Marks runs that died without anyone noticing. A run with no live attempt
   and no activity for longer than the threshold is not "still going" - it
   is dead, and the admin report needs to say so. */
CREATE OR ALTER PROCEDURE etl.SweepRuns
    @OlderThanMinutes INT = NULL,   -- NULL = use the StalledRunMinutes setting
    @RowsAbandoned    INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @RowsAbandoned = 0;

    BEGIN TRY
        DECLARE @Now       DATETIME2(3) = SYSUTCDATETIME();
        DECLARE @Threshold INT = ISNULL(@OlderThanMinutes, etl.GetSettingInt(N'StalledRunMinutes', 240));
        DECLARE @NodeID    UNIQUEIDENTIFIER = etl.CurrentNodeID();

        UPDATE r
        SET    r.Outcome    = N'Abandoned',
               r.EndedAtUtc = @Now,
               r.Message    = CONCAT(N'Abandoned by SweepRuns after ', @Threshold, N' minutes without activity.')
        FROM   etl.Run AS r
        WHERE  r.NodeID  = @NodeID
          AND  r.Outcome = N'Started'
          AND  NOT EXISTS (SELECT 1 FROM etl.Activity AS a
                           WHERE a.NodeID = r.NodeID AND a.RunID = r.RunID AND a.Status = N'Started')
          AND  DATEDIFF(MINUTE,
                        (SELECT ISNULL(MAX(ISNULL(a2.EndedAtUtc, a2.StartedAtUtc)), r.StartedAtUtc)
                         FROM etl.Activity AS a2
                         WHERE a2.NodeID = r.NodeID AND a2.RunID = r.RunID),
                        @Now) > @Threshold;

        SET @RowsAbandoned = @@ROWCOUNT;
        RETURN 0;
    END TRY
    BEGIN CATCH
        INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage)
        VALUES (N'etl.SweepRuns', ERROR_NUMBER(), ERROR_MESSAGE());
        RETURN 0;
    END CATCH
END
