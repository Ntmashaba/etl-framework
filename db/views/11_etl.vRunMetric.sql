/* Metrics with run and step context attached. This is where reconciliation
   numbers surface - rows in, rows rejected, rows out - without the logger
   ever having known what any of them meant. */
CREATE OR ALTER VIEW etl.vRunMetric
AS
SELECT
    m.ActivityID,
    a.NodeID,
    a.RunID,
    r.ProcessCode,
    r.ProcessName,
    s.StepCode,
    s.StepName,
    a.AttemptNo,
    a.Status             AS AttemptStatus,
    m.MetricCode,
    m.MetricValue,
    m.MetricText,
    m.RecordedAtUtc,
    CAST(r.StartedAtUtc AS DATE) AS RunStartedDate
FROM etl.ActivityMetric AS m
JOIN etl.Activity AS a ON a.ActivityID = m.ActivityID
JOIN etl.vRun     AS r ON r.NodeID = a.NodeID AND r.RunID = a.RunID
LEFT JOIN etlcfg.Step AS s ON s.StepID = a.StepID;
