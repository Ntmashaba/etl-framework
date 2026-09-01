/* The vocabulary of steps belonging to a process.

   NOTE THE ABSENCE OF A SEQUENCE COLUMN. This is deliberate and load-bearing.
   Ordering belongs to the orchestrator (ADF pipeline, SSIS package). A
   sequence number here would invite someone to loop over this table, which
   reintroduces orchestration-in-config - the exact thing the design rejects.

   This table exists so that a typo'd step code fails at the call, rather
   than silently logging a step nobody ever checks. */

CREATE TABLE etlcfg.Step (
    StepID                  INT IDENTITY(1,1) NOT NULL,
    ProcessID               INT               NOT NULL,
    StepCode                NVARCHAR(100)     NOT NULL,
    StepName                NVARCHAR(200)     NOT NULL,
    Description             NVARCHAR(1000)    NULL,
    MaxAttempts             INT               NOT NULL CONSTRAINT DF_Step_MaxAttempts DEFAULT (1),
    IsRetryable             BIT               NOT NULL CONSTRAINT DF_Step_IsRetryable DEFAULT (1),
    BackoffSeconds          INT               NOT NULL CONSTRAINT DF_Step_Backoff     DEFAULT (0),
    OrphanThresholdSeconds  INT               NOT NULL CONSTRAINT DF_Step_Orphan      DEFAULT (3600),
    IsActive                BIT               NOT NULL CONSTRAINT DF_Step_IsActive    DEFAULT (1),
    CreatedAtUtc            DATETIME2(3)      NOT NULL CONSTRAINT DF_Step_Created     DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_Step         PRIMARY KEY CLUSTERED (StepID),
    CONSTRAINT UQ_StepCode     UNIQUE (ProcessID, StepCode),
    CONSTRAINT FK_Step_Process FOREIGN KEY (ProcessID) REFERENCES etlcfg.Process (ProcessID),
    CONSTRAINT CK_Step_MaxAttempts CHECK (MaxAttempts > 0),
    CONSTRAINT CK_Step_Orphan      CHECK (OrphanThresholdSeconds > 0)
);
