/* ==================================================================
   SAMPLE: registering a second, unrelated process.

   Its purpose is diagnostic. If the framework handles both this and the
   scenario process without special-casing either, it is genuinely a
   framework. If this one is awkward, the leak has been found while it is
   still cheap to fix.

   Note what is NOT here: any ordering. The ADF pipeline or SSIS package
   calls these steps in sequence; the registry only says they exist.
   ================================================================== */

EXEC etlcfg.RegisterProcess
     @ProcessCode      = N'REFDATA_NIGHTLY',
     @ProcessName      = N'Nightly reference data refresh',
     @Description      = N'Pulls reference data from source and republishes conformed views.',
     @MaxTotalAttempts = 20;

EXEC etlcfg.RegisterStep
     @ProcessCode            = N'REFDATA_NIGHTLY',
     @StepCode               = N'REFDATA_EXTRACT',
     @StepName               = N'Extract reference data to landing',
     @MaxAttempts            = 3,      -- network-bound, worth retrying
     @IsRetryable            = 1,
     @BackoffSeconds         = 30,
     @OrphanThresholdSeconds = 900;

EXEC etlcfg.RegisterStep
     @ProcessCode            = N'REFDATA_NIGHTLY',
     @StepCode               = N'REFDATA_VALIDATE',
     @StepName               = N'Validate landed reference data',
     @MaxAttempts            = 1,
     @IsRetryable            = 0,      -- fails identically every time; do not burn attempts
     @OrphanThresholdSeconds = 300;

EXEC etlcfg.RegisterStep
     @ProcessCode            = N'REFDATA_NIGHTLY',
     @StepCode               = N'REFDATA_PUBLISH',
     @StepName               = N'Publish conformed reference data',
     @MaxAttempts            = 2,
     @IsRetryable            = 1,
     @OrphanThresholdSeconds = 1800;
