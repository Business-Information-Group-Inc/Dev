/*
    JF Electric Field Ticket source and destination plan | DNBY Viewpoint

    Run first. This batch reads the FT=Y contract cross-reference and shows
    missing setup, customer POs, job mappings, and the billed/unbilled volume.
    Writes are limited to local temporary tables.

    Set @ReviewLegacyJob to a source job to list candidate LegacyCostKeyID
    values. Set @ExportAllCandidateKeys only when exporting the full manifest.
    Set @ReviewDestinationContract to list actual destination JCCD keys once
    the data pass has loaded the new contract and its jobs. Match the keys
    using the approved conversion mapping before running script 02.
*/
SET NOCOUNT ON;

DECLARE @ReviewLegacyJob varchar(10) = NULL;
DECLARE @ExportAllCandidateKeys bit = 0;
DECLARE @ReviewDestinationContract varchar(10) = NULL;
DECLARE @ReviewDestinationJCCo tinyint = 130;

IF DB_NAME() <> N'Viewpoint'
    THROW 51000, 'Select the intended Viewpoint database.', 1;

DROP TABLE IF EXISTS #FTReadyContract, #FTReadyJob, #FTReadyJobMap, #FTSourcePM, #FTPMMapping,
                     #FTHistoricalPM, #FTSourceJob, #FTSourceCost, #FTVerifiedSourceBill;
