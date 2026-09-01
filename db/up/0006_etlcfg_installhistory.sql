/* Framework version and contract version are tracked separately and deliberately.
   A client can be several framework versions behind and remain fine, provided the
   contract their procs were written against has not changed. */

CREATE TABLE etlcfg.InstallHistory (
    InstallID         INT IDENTITY(1,1) NOT NULL,
    FrameworkVersion  NVARCHAR(20)   NOT NULL,
    ContractVersion   NVARCHAR(20)   NOT NULL,
    AppliedAtUtc      DATETIME2(3)   NOT NULL CONSTRAINT DF_Install_At DEFAULT (SYSUTCDATETIME()),
    AppliedBy         NVARCHAR(128)  NOT NULL CONSTRAINT DF_Install_By DEFAULT (SUSER_SNAME()),
    Notes             NVARCHAR(1000) NULL,
    CONSTRAINT PK_InstallHistory PRIMARY KEY CLUSTERED (InstallID)
);
