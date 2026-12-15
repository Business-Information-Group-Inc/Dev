/*
    JF Electric Field Tickets | DNBY Viewpoint | company 230

    Run the entire script in SSMS to preview Owner Job No for the committed mock.
    Only a session-local temp table is written. This script has no apply mode.

    The journal identifies the exact tickets in the batch. Each loader-created
    ticket's notes contain the legacy company and job, including for historical
    tickets grouped by job and bill. Use that job's original contract to read
    Customer Reference in CV_Viewpoint_Source. Propose the trimmed Customer
    Reference for a blank Owner Job No on a ticket that matches the journal.
    The legacy job description is shown for comparison. A blank Customer
    Reference still requires a source decision.
*/
SET NOCOUNT ON;
SET LOCK_TIMEOUT 15000;

DECLARE @RunID uniqueidentifier = '06c9d566-5966-4628-93f4-bbe685f6761b';
DECLARE @JCCo tinyint = 230;
DECLARE @LoadMarker varchar(40) = 'JF Electric Field Ticket load/';
DECLARE @ExpectedTickets bigint;
DECLARE @OwnerJobNoBytes smallint;

IF DB_NAME() <> N'Viewpoint'
    THROW 51200, 'Select the Viewpoint database on DNBY.', 1;

SELECT @ExpectedTickets = ExpectedTickets
FROM dbo.JFFieldTicketLoadJournal
WHERE RunID = @RunID AND JCCo = @JCCo AND EntryType = 'R' AND RolledBackAt IS NULL;

IF @ExpectedTickets IS NULL
    THROW 51201, 'The committed company 230 load journal was not found.', 1;

SELECT @OwnerJobNoBytes = max_length
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.vJCFT') AND name = N'OwnerJobNo' AND system_type_id = 167;

IF @OwnerJobNoBytes IS NULL OR @OwnerJobNoBytes <= 0
    THROW 51203, 'Could not confirm the varchar Owner Job No field width.', 1;

DROP TABLE IF EXISTS #OwnerJobNoPreview;

SELECT journal.KeyID AS TicketKeyID, @JCCo AS JCCo, journal.TicketNumber AS FieldTicket,
       RTRIM(ticket.Contract) AS DestinationContract, ticket.Status AS TicketStatus,
       clean.CustomerPO, clean.CurrentOwnerJobNo, legacy.LegacyJCCo,
       RTRIM(job.Job) COLLATE DATABASE_DEFAULT AS LegacyJob,
       RTRIM(job.Contract) COLLATE DATABASE_DEFAULT AS LegacyContract,
       clean.LegacyCustomerReference, clean.LegacyJobDescription,
       DATALENGTH(clean.LegacyJobDescription) AS LegacyJobDescriptionBytes,
       CONVERT(bit, ISNULL(journalCheck.MatchesLoad, 0)) AS TicketMatchesLoad,
       sourceReview.SourceComparison, disposition.PreviewDisposition,
       CASE WHEN disposition.PreviewDisposition = 'Proposed' THEN clean.LegacyCustomerReference END AS ProposedOwnerJobNo
INTO #OwnerJobNoPreview
FROM dbo.JFFieldTicketLoadJournal AS journal
LEFT JOIN dbo.vJCFT AS ticket
    ON ticket.KeyID = journal.KeyID AND ticket.JCCo = journal.JCCo
    AND ticket.FieldTicket = journal.TicketNumber
OUTER APPLY (
    SELECT CONVERT(bit, 1) AS MatchesLoad
    WHERE journal.PostHash = HASHBYTES('SHA2_256',
        (SELECT ticket.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER))
) AS journalCheck
CROSS APPLY (
    VALUES (CASE WHEN LEFT(ticket.Notes, LEN(@LoadMarker)) = @LoadMarker
                 THEN SUBSTRING(ticket.Notes, LEN(@LoadMarker) + 1, 80) END)
) AS marker (GroupCode)
CROSS APPLY (VALUES (NULLIF(CHARINDEX('-', marker.GroupCode, 8), 0))) AS companyToken (EndPosition)
CROSS APPLY (
    VALUES (
        TRY_CONVERT(tinyint, SUBSTRING(marker.GroupCode, 8,
            CASE WHEN companyToken.EndPosition > 8 THEN companyToken.EndPosition - 8 END)),
        SUBSTRING(marker.GroupCode, companyToken.EndPosition + 1, 10)
    )
) AS legacy (LegacyJCCo, LegacyJob)
LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS job
    ON job.JCCo = legacy.LegacyJCCo AND job.Job = legacy.LegacyJob COLLATE DATABASE_DEFAULT
    AND LEFT(marker.GroupCode, 7) IN ('MOCK-B-', 'MOCK-U-')
    AND legacy.LegacyJob COLLATE Latin1_General_100_BIN2 LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9].[0-9][0-9]'
    AND SUBSTRING(marker.GroupCode, companyToken.EndPosition + 11, 1) = '-'
LEFT JOIN CV_Viewpoint_Source.dbo.bJCCM AS legacyContract
    ON legacyContract.JCCo = job.JCCo AND legacyContract.Contract = job.Contract
CROSS APPLY (
    VALUES (
        NULLIF(LTRIM(RTRIM(ticket.CustomerPO)), ''),
        NULLIF(LTRIM(RTRIM(ticket.OwnerJobNo)), ''),
        NULLIF(LTRIM(RTRIM(legacyContract.CustomerReference)), '') COLLATE DATABASE_DEFAULT,
        NULLIF(LTRIM(RTRIM(job.Description)), '') COLLATE DATABASE_DEFAULT
    )
) AS clean (CustomerPO, CurrentOwnerJobNo, LegacyCustomerReference, LegacyJobDescription)
CROSS APPLY (
    VALUES (CASE
        WHEN ticket.KeyID IS NULL THEN 'Ticket missing'
        WHEN job.KeyID IS NULL THEN 'Legacy job not resolved'
        WHEN legacyContract.KeyID IS NULL THEN 'Legacy contract not resolved'
        WHEN clean.LegacyCustomerReference IS NULL THEN 'Blank Customer Reference'
        WHEN clean.LegacyJobDescription IS NULL THEN 'Blank legacy job description'
        WHEN clean.LegacyCustomerReference <> clean.LegacyJobDescription THEN 'Mismatch'
        ELSE 'Agree'
    END)
) AS sourceReview (SourceComparison)
CROSS APPLY (
    VALUES (CASE
        WHEN ticket.KeyID IS NULL THEN 'Ticket missing'
        WHEN clean.CurrentOwnerJobNo IS NOT NULL THEN 'Owner Job No already populated'
        WHEN journalCheck.MatchesLoad IS NULL THEN 'Ticket changed since the load'
        WHEN sourceReview.SourceComparison IN ('Legacy job not resolved', 'Legacy contract not resolved',
                                               'Blank Customer Reference') THEN sourceReview.SourceComparison
        WHEN DATALENGTH(clean.LegacyCustomerReference) > @OwnerJobNoBytes
            THEN 'Value exceeds Owner Job No length'
        ELSE 'Proposed'
    END)
) AS disposition (PreviewDisposition)
WHERE journal.RunID = @RunID AND journal.JCCo = @JCCo AND journal.EntryType = 'T';

IF (SELECT COUNT_BIG(*) FROM #OwnerJobNoPreview) <> @ExpectedTickets
   OR (SELECT COUNT_BIG(DISTINCT TicketKeyID) FROM #OwnerJobNoPreview) <> @ExpectedTickets
    THROW 51202, 'The preview rows do not reconcile to the committed ticket journal.', 1;

SELECT '01 Owner Job No preview summary' AS ResultSet, SYSUTCDATETIME() AS PreviewedAtUtc,
       @RunID AS RunID, @JCCo AS JCCo, @ExpectedTickets AS JournaledTickets,
       COUNT_BIG(CASE WHEN PreviewDisposition = 'Proposed' THEN 1 END) AS Proposed,
       COUNT_BIG(CASE WHEN SourceComparison = 'Mismatch' THEN 1 END) AS Mismatches,
       COUNT_BIG(CASE WHEN SourceComparison = 'Mismatch' AND PreviewDisposition = 'Proposed'
                      THEN 1 END) AS ProposedOnMismatches,
       COUNT_BIG(CASE WHEN SourceComparison = 'Blank Customer Reference' THEN 1 END) AS BlankCustomerReferences,
       COUNT_BIG(CASE WHEN PreviewDisposition = 'Owner Job No already populated' THEN 1 END) AS ExistingOwnerJobNos,
       COUNT_BIG(CASE WHEN TicketMatchesLoad = 0 THEN 1 END) AS MissingOrChangedTickets,
       COUNT_BIG(CASE WHEN SourceComparison IN ('Ticket missing', 'Legacy job not resolved',
                                               'Legacy contract not resolved')
                      THEN 1 END) AS OtherSourceFindings
FROM #OwnerJobNoPreview;

SELECT '02 Proposed values' AS ResultSet, p.*
FROM #OwnerJobNoPreview AS p
WHERE PreviewDisposition = 'Proposed'
ORDER BY DestinationContract, FieldTicket;

SELECT '03 Legacy job description differs' AS ResultSet, p.*
FROM #OwnerJobNoPreview AS p
WHERE SourceComparison = 'Mismatch'
ORDER BY LegacyJCCo, LegacyContract, LegacyJob, FieldTicket;

SELECT '04 Blank Customer References' AS ResultSet, p.*
FROM #OwnerJobNoPreview AS p
WHERE SourceComparison = 'Blank Customer Reference'
ORDER BY LegacyJCCo, LegacyContract, LegacyJob, FieldTicket;

SELECT '05 Other findings' AS ResultSet, p.*
FROM #OwnerJobNoPreview AS p
WHERE PreviewDisposition <> 'Proposed'
  AND PreviewDisposition <> 'Blank Customer Reference'
ORDER BY DestinationContract, FieldTicket;
