/* Registers the conformance process. This is what a client site runs to
   prove an install worked without touching real data, and what we run as a
   regression suite before every release. */
SET NOCOUNT ON;

EXEC etlcfg.RegisterProcess
     @ProcessCode      = N'FRAMEWORK_SELFTEST',
     @ProcessName      = N'Framework self test',
     @Description      = N'Trivial process used to verify an install. Does no real work.',
     @MaxTotalAttempts = 20,
     @IsFrameworkOwned = 1;

EXEC etlcfg.RegisterStep
     @ProcessCode = N'FRAMEWORK_SELFTEST', @StepCode = N'SELFTEST_A',
     @StepName = N'Self test step A', @MaxAttempts = 1, @OrphanThresholdSeconds = 60;

EXEC etlcfg.RegisterStep
     @ProcessCode = N'FRAMEWORK_SELFTEST', @StepCode = N'SELFTEST_B',
     @StepName = N'Self test step B', @MaxAttempts = 1, @OrphanThresholdSeconds = 60;

EXEC etlcfg.RegisterStep
     @ProcessCode = N'FRAMEWORK_SELFTEST', @StepCode = N'SELFTEST_C',
     @StepName = N'Self test step C (fails deliberately)',
     @MaxAttempts = 2, @IsRetryable = 1, @OrphanThresholdSeconds = 60;
