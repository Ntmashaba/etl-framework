/* A process is the parent job. Registering one is a design-time act. */

CREATE TABLE etlcfg.Process (
    ProcessID         INT IDENTITY(1,1) NOT NULL,
    ProcessCode       NVARCHAR(100)     NOT NULL,
    ProcessName       NVARCHAR(200)     NOT NULL,
    Description       NVARCHAR(1000)    NULL,
    MaxTotalAttempts  INT               NOT NULL CONSTRAINT DF_Process_MaxTotal  DEFAULT (50),
    IsActive          BIT               NOT NULL CONSTRAINT DF_Process_IsActive  DEFAULT (1),
    IsFrameworkOwned  BIT               NOT NULL CONSTRAINT DF_Process_Owned     DEFAULT (0),
    CreatedAtUtc      DATETIME2(3)      NOT NULL CONSTRAINT DF_Process_Created   DEFAULT (SYSUTCDATETIME()),
    CreatedBy         NVARCHAR(128)     NOT NULL CONSTRAINT DF_Process_CreatedBy DEFAULT (SUSER_SNAME()),
    CONSTRAINT PK_Process     PRIMARY KEY CLUSTERED (ProcessID),
    CONSTRAINT UQ_ProcessCode UNIQUE (ProcessCode),
    CONSTRAINT CK_Process_MaxTotal CHECK (MaxTotalAttempts > 0)
);
