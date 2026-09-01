/* Config view: the registered vocabulary. Use as a dimension in Power BI.
   Note there is no ordering column - steps are a set, not a sequence. */
CREATE OR ALTER VIEW etl.vProcessStep
AS
SELECT
    p.ProcessID,
    p.ProcessCode,
    p.ProcessName,
    p.IsActive               AS ProcessIsActive,
    p.MaxTotalAttempts,
    s.StepID,
    s.StepCode,
    s.StepName,
    s.Description            AS StepDescription,
    s.MaxAttempts,
    s.IsRetryable,
    s.BackoffSeconds,
    s.OrphanThresholdSeconds,
    s.IsActive               AS StepIsActive,
    CONCAT(p.ProcessCode, N'.', s.StepCode) AS StepFullCode
FROM etlcfg.Process AS p
LEFT JOIN etlcfg.Step AS s ON s.ProcessID = p.ProcessID;
