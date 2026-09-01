/* ------------------------------------------------------------------
   The classification that lets a step signal its own failure mode.

   ADF cannot tell a deadlock from a validation failure - left alone it
   will retry both. So the step classifies and signals:

     transient      -> THROW, and the orchestrator's retry policy engages
     deterministic  -> record the outcome and RETURN without throwing

   Kept in one place so the list does not get copy-pasted into every proc.
   ------------------------------------------------------------------ */
CREATE OR ALTER FUNCTION etl.IsTransientError (@ErrorNumber INT)
RETURNS BIT
AS
BEGIN
    RETURN CASE WHEN @ErrorNumber IN (
        -- Concurrency
        1204,   -- lock manager out of locks
        1205,   -- deadlock victim
        1222,   -- lock request timeout
        8645,   -- memory grant timeout
        8651,   -- low memory
        -- Resource
        701,    -- out of memory
        802,    -- no buffer pool space
        9002,   -- transaction log full
        -2,     -- client timeout
        -- Connectivity
        233, 64, 10053, 10054, 10060, 40613, 4060, 40143, 40197,
        -- Azure SQL throttling and reconfiguration
        10928, 10929, 40501, 49918, 49919, 49920,
        -- Transient consistency
        615, 921, 4221
    ) THEN 1 ELSE 0 END;
END
