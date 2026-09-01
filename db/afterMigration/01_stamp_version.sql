/* EveryTime script. Records what was deployed.

   Framework version and contract version are stamped separately on purpose:
   a client can be several framework versions behind and remain fine, so long
   as the contract their procs were written against has not changed.

   Bump these two literals as part of the release, and keep /VERSION in sync. */
SET NOCOUNT ON;

DECLARE @FrameworkVersion NVARCHAR(20) = N'0.1.0';
DECLARE @ContractVersion  NVARCHAR(20) = N'1.0';

DECLARE @LastFw NVARCHAR(20), @LastCt NVARCHAR(20);
SELECT TOP (1) @LastFw = FrameworkVersion, @LastCt = ContractVersion
FROM   etlcfg.InstallHistory
ORDER  BY InstallID DESC;

IF @LastFw IS NULL OR @LastFw <> @FrameworkVersion OR @LastCt <> @ContractVersion
BEGIN
    INSERT INTO etlcfg.InstallHistory (FrameworkVersion, ContractVersion, Notes)
    VALUES (@FrameworkVersion, @ContractVersion,
            CASE WHEN @LastFw IS NULL THEN N'Initial install'
                 ELSE CONCAT(N'Upgrade from ', @LastFw, N' (contract ', @LastCt, N')') END);
END
