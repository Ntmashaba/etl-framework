/* Gantt-shaped: every activity in a run with its offset from the run start.
   Feeds a timeline visual without the report needing to compute offsets. */
CREATE OR ALTER VIEW etl.vRunTimeline
AS
SELECT
    a.ActivityID,
    a.NodeID,
    a.RunID,
    p.ProcessCode,
    a.ActivityTypeCode,
    a.ActivityName,
    s.StepCode,
    a.AttemptNo,
    a.Status,
    a.StartedAtUtc,
    ISNULL(a.EndedAtUtc, SYSUTCDATETIME()) AS EffectiveEndAtUtc,
    DATEDIFF(SECOND, r.StartedAtUtc, a.StartedAtUtc) AS OffsetSeconds,
    DATEDIFF(SECOND, a.StartedAtUtc, ISNULL(a.EndedAtUtc, SYSUTCDATETIME())) AS DurationSeconds,
    CAST(CASE WHEN a.EndedAtUtc IS NULL THEN 1 ELSE 0 END AS BIT) AS IsOpen
FROM etl.Activity AS a
JOIN etl.Run AS r ON r.NodeID = a.NodeID AND r.RunID = a.RunID
JOIN etlcfg.Process AS p ON p.ProcessID = r.ProcessID
LEFT JOIN etlcfg.Step AS s ON s.StepID = a.StepID;
