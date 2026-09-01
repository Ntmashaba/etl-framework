/* Framework settings. Rows, not package config - a client install differs
   from base by a diffable set of rows. */

CREATE TABLE etlcfg.Setting (
    SettingKey    NVARCHAR(100)  NOT NULL,
    SettingValue  NVARCHAR(1000) NULL,
    Description   NVARCHAR(1000) NULL,
    UpdatedAtUtc  DATETIME2(3)   NOT NULL CONSTRAINT DF_Setting_Updated DEFAULT (SYSUTCDATETIME()),
    UpdatedBy     NVARCHAR(128)  NOT NULL CONSTRAINT DF_Setting_By      DEFAULT (SUSER_SNAME()),
    CONSTRAINT PK_Setting PRIMARY KEY CLUSTERED (SettingKey)
);
GO

/* NodeID identifies this installation - one database on one server.
   Generated once, here, and never regenerated: a run spanning three
   databases writes three Run rows under one RunID, distinguished by NodeID. */
INSERT INTO etlcfg.Setting (SettingKey, SettingValue, Description)
VALUES
    (N'NodeID',            CONVERT(NVARCHAR(50), NEWID()),
        N'Stable identifier for this framework installation. Never change after first install.'),
    (N'NodeName',          CAST(SERVERPROPERTY('ServerName') AS NVARCHAR(200)) + N'/' + DB_NAME(),
        N'Human-readable name for this node.'),
    (N'NodeRole',          N'Node',
        N'Node = hosts steps. Hub = aggregates logs from other nodes for reporting.'),
    (N'RetentionDays',     N'180',
        N'Default retention for log history. Used by etl.PurgeLog.'),
    (N'StalledRunMinutes', N'240',
        N'A run with no activity for this long is reported as Stalled.');
