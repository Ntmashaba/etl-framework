/* ==================================================================
   Runs the conformance test as the last act of a deployment.

   The .ENV.CI. token in the filename means grate only runs this when
   invoked with --env=CI. Without that flag the script is skipped
   entirely, so production deployments do not write and delete test rows.

   etl.RunSelfTest throws on any failed assertion, which fails the grate
   run, which fails the pipeline. That removes the need for a separate
   verification step with its own connection and its own authentication
   problem - which on a hosted agent is the flakiest part of the whole
   deployment.
   ================================================================== */
EXEC etl.RunSelfTest;
