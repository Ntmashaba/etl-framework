/* Framework schemas.
   etl    - framework objects. Programmable objects are recreated on upgrade;
            tables here hold operational history and are migrated, never dropped.
   etlcfg - client configuration and install history. Migrated, never dropped. */

IF SCHEMA_ID('etl') IS NULL
    EXEC ('CREATE SCHEMA etl');

IF SCHEMA_ID('etlcfg') IS NULL
    EXEC ('CREATE SCHEMA etlcfg');
