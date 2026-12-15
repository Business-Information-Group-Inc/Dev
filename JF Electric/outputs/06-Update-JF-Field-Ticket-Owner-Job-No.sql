/*
    JF Electric Field Tickets | DNBY Viewpoint | company 230

    Run in SSMS with @Apply = 0 to review the proposed and held rows.
    Set @Apply = 1 only after reviewing the results for this RunID.

    Owner Job No comes from the trimmed legacy contract Customer Reference.
    When that is blank, extract a single work order from the legacy job
    description using formats found in the legacy contract master. Review
    descriptions with no recognized work order, multiple work orders, or a
    note directing the reader to another job.

    Apply uses Vista's ticket view and the existing load/rollback lock. After
    verifying that only Owner Job No changed on each ticket, it refreshes those
    ticket fingerprints in the original journal within the same transaction.
    Script 04 can still roll back the entire Field Ticket load by the same RunID.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET LOCK_TIMEOUT 15000;

DECLARE @Apply bit = 0;
DECLARE @RunID uniqueidentifier = '06c9d566-5966-4628-93f4-bbe685f6761b';
DECLARE @JCCo tinyint = 230;
DECLARE @ExpectedFromCustomerReference bigint = 5919;
DECLARE @ExpectedFromParsedDescription bigint = 263;
DECLARE @ExpectedWithoutWorkOrder bigint = 222;
DECLARE @ExpectedWithMultipleWorkOrders bigint = 4;
DECLARE @ExpectedJobRedirects bigint = 1;
DECLARE @LoadMarker varchar(40) = 'JF Electric Field Ticket load/';
DECLARE @DescriptionDelimiters varchar(40) = CHAR(9) + CHAR(10) + CHAR(13) + '.,;:()[]{}#&+!?"''-\';

IF DB_NAME() <> N'Viewpoint'
    THROW 51300, 'Select the Viewpoint database on DNBY.', 1;

IF @Apply = 1 AND @@TRANCOUNT <> 0
    THROW 51301, 'Run apply mode in a fresh SSMS session.', 1;

DECLARE @OwnerJobNoBytes smallint;
SELECT @OwnerJobNoBytes = max_length
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.vJCFT') AND name = N'OwnerJobNo' AND system_type_id = 167;

IF @OwnerJobNoBytes <> 30 OR @OwnerJobNoBytes IS NULL
    THROW 51302, 'The Owner Job No field is not the reviewed varchar(30) field.', 1;

DROP TABLE IF EXISTS #OwnerJobNoPlan, #OwnerJobNoUpdated, #OwnerJobNoVerified;

BEGIN TRY
    IF @Apply = 1
    BEGIN
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        EXEC @LockResult = sys.sp_getapplock @Resource = 'JF Electric Field Ticket load',
            @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0
            THROW 51303, 'Could not lock the Field Ticket load and rollback.', 1;
    END;

    DECLARE @ExpectedTickets bigint;
    SELECT @ExpectedTickets = ExpectedTickets
    FROM dbo.JFFieldTicketLoadJournal
    WHERE RunID = @RunID AND JCCo = @JCCo AND EntryType = 'R' AND RolledBackAt IS NULL;

    IF @ExpectedTickets IS NULL OR @ExpectedTickets <> 6409
        THROW 51304, 'The reviewed company 230 load journal was not found.', 1;

    SELECT journal.KeyID AS TicketKeyID, journal.TicketNumber AS FieldTicket,
           RTRIM(ticket.Contract) AS DestinationContract, ticket.Status AS TicketStatus,
           ticket.CustomerPO, ticket.OwnerJobNo AS CurrentOwnerJobNo,
           legacy.LegacyJCCo, RTRIM(job.Job) COLLATE DATABASE_DEFAULT AS LegacyJob,
           RTRIM(job.Contract) COLLATE DATABASE_DEFAULT AS LegacyContract,
           source.LegacyCustomerReference, source.LegacyJobDescription,
           parsed.WorkOrderCount, parsed.WorkOrders AS WorkOrdersInDescription, choice.SourceField,
           choice.OwnerJobNo AS ProposedOwnerJobNo, DATALENGTH(choice.OwnerJobNo) AS ProposedBytes,
           journal.PostHash AS BeforeHash,
           HASHBYTES('SHA2_256', JSON_MODIFY(fingerprint.TicketJson, '$.OwnerJobNo', N'')) AS NonOwnerJobNoHash,
           candidate.Disposition
    INTO #OwnerJobNoPlan
    FROM dbo.JFFieldTicketLoadJournal AS journal
    LEFT JOIN dbo.vJCFT AS ticket
        ON ticket.KeyID = journal.KeyID AND ticket.JCCo = journal.JCCo
        AND ticket.FieldTicket = journal.TicketNumber
    CROSS APPLY (VALUES (
        (SELECT ticket.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)
    )) AS fingerprint (TicketJson)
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
    LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS job WITH (HOLDLOCK)
        ON job.JCCo = legacy.LegacyJCCo AND job.Job = legacy.LegacyJob COLLATE DATABASE_DEFAULT
        AND LEFT(marker.GroupCode, 7) IN ('MOCK-B-', 'MOCK-U-')
        AND legacy.LegacyJob COLLATE Latin1_General_100_BIN2 LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9].[0-9][0-9]'
        AND SUBSTRING(marker.GroupCode, companyToken.EndPosition + 11, 1) = '-'
    LEFT JOIN CV_Viewpoint_Source.dbo.bJCCM AS legacyContract WITH (HOLDLOCK)
        ON legacyContract.JCCo = job.JCCo AND legacyContract.Contract = job.Contract
    CROSS APPLY (
        VALUES (
            NULLIF(LTRIM(RTRIM(legacyContract.CustomerReference)), '') COLLATE DATABASE_DEFAULT,
            NULLIF(LTRIM(RTRIM(job.Description)), '') COLLATE DATABASE_DEFAULT
        )
    ) AS source (LegacyCustomerReference, LegacyJobDescription)
    CROSS APPLY (
        VALUES (CASE WHEN UPPER(source.LegacyJobDescription) COLLATE Latin1_General_100_BIN2
                     LIKE 'USE [0-9][0-9][0-9][0-9][0-9][0-9][0-9].[0-9][0-9]%'
                    THEN 1 ELSE 0 END)
    ) AS routing (PointsToAnotherJob)
    /* Keep numeric slash suffixes. Split a slash leading into another ID. */
    OUTER APPLY (
        SELECT COUNT_BIG(*) AS WorkOrderCount, MIN(candidates.WorkOrder) AS SingleWorkOrder,
               STRING_AGG(CONVERT(varchar(max), candidates.WorkOrder), ', ')
                   WITHIN GROUP (ORDER BY candidates.WorkOrder) AS WorkOrders
        FROM (
            SELECT DISTINCT term.value AS WorkOrder
            FROM STRING_SPLIT(
                TRANSLATE(UPPER(source.LegacyJobDescription) COLLATE Latin1_General_100_BIN2,
                          @DescriptionDelimiters, REPLICATE(' ', LEN(@DescriptionDelimiters))), ' '
            ) AS word
            CROSS APPLY STRING_SPLIT(word.value, CASE WHEN word.value LIKE '%/[A-Z]%' THEN '/' ELSE CHAR(31) END) AS term
            CROSS APPLY (VALUES (CHARINDEX('/', term.value))) AS slash (Position)
            CROSS APPLY (
                VALUES (
                    LEFT(term.value, CASE WHEN slash.Position > 0 THEN slash.Position - 1 ELSE LEN(term.value) END),
                    CASE WHEN slash.Position > 0 THEN SUBSTRING(term.value, slash.Position + 1, LEN(term.value)) END
                )
            ) AS parts (BaseReference, Suffix)
            WHERE source.LegacyCustomerReference IS NULL
              AND (
                   ((parts.BaseReference LIKE '[ACHIKLS][0-9][0-9][0-9][0-9][0-9][0-9]'
                     OR parts.BaseReference LIKE '[IK][ABC][0-9][0-9][0-9][0-9][0-9]')
                    AND (parts.Suffix IS NULL OR parts.Suffix LIKE '[0-9][0-9][0-9]'))
                   OR (parts.BaseReference LIKE 'J[0-9][A-Z0-9][A-Z0-9][A-Z0-9]' AND parts.Suffix IS NULL)
              )
        ) AS candidates
    ) AS parsed
    CROSS APPLY (
        VALUES (
            CASE WHEN source.LegacyCustomerReference IS NOT NULL THEN 'Legacy Customer Reference'
                 WHEN parsed.WorkOrderCount = 1 AND routing.PointsToAnotherJob = 0
                    THEN 'Work order from Legacy Job Description' END,
            COALESCE(source.LegacyCustomerReference,
                     CASE WHEN parsed.WorkOrderCount = 1 AND routing.PointsToAnotherJob = 0
                          THEN parsed.SingleWorkOrder COLLATE DATABASE_DEFAULT END)
        )
    ) AS choice (SourceField, OwnerJobNo)
    CROSS APPLY (
        VALUES (CASE
            WHEN ticket.KeyID IS NULL THEN 'Ticket missing'
            WHEN journal.PostHash IS NULL OR journal.PostHash <> HASHBYTES('SHA2_256', fingerprint.TicketJson)
                THEN 'Ticket changed since journal'
            WHEN ISNULL(ticket.Status, '') NOT IN ('B', 'O') THEN 'Ticket status requires review'
            WHEN job.KeyID IS NULL THEN 'Legacy job not resolved'
            WHEN legacyContract.KeyID IS NULL THEN 'Legacy contract not resolved'
            WHEN choice.OwnerJobNo IS NULL AND NULLIF(LTRIM(RTRIM(ticket.OwnerJobNo)), '') IS NOT NULL
                THEN 'Owner Job No already populated'
            WHEN source.LegacyCustomerReference IS NULL AND routing.PointsToAnotherJob = 1
                THEN 'Description points to another legacy job'
            WHEN source.LegacyCustomerReference IS NULL AND parsed.WorkOrderCount > 1
                THEN 'Multiple work orders in legacy job description'
            WHEN choice.OwnerJobNo IS NULL THEN 'No recognized work order in legacy job description'
            WHEN DATALENGTH(choice.OwnerJobNo) > @OwnerJobNoBytes THEN 'Value exceeds 30 bytes'
            WHEN CONVERT(varbinary(30), ticket.OwnerJobNo) = CONVERT(varbinary(30), choice.OwnerJobNo)
                THEN 'Already matches'
            WHEN NULLIF(LTRIM(RTRIM(ticket.OwnerJobNo)), '') IS NOT NULL THEN 'Owner Job No already populated'
            ELSE 'Ready'
        END)
    ) AS candidate (Disposition)
    WHERE journal.RunID = @RunID AND journal.JCCo = @JCCo AND journal.EntryType = 'T';

    IF (SELECT COUNT_BIG(*) FROM #OwnerJobNoPlan) <> @ExpectedTickets
       OR (SELECT COUNT_BIG(DISTINCT TicketKeyID) FROM #OwnerJobNoPlan) <> @ExpectedTickets
        THROW 51305, 'The update plan does not reconcile to the ticket journal.', 1;

    DECLARE @Ready bigint, @AlreadyMatches bigint, @FromCustomerReference bigint,
            @FromParsedDescription bigint, @WithoutWorkOrder bigint, @WithMultipleWorkOrders bigint,
            @JobRedirects bigint, @Held bigint;

    SELECT @Ready = COUNT_BIG(CASE WHEN Disposition = 'Ready' THEN 1 END),
           @AlreadyMatches = COUNT_BIG(CASE WHEN Disposition = 'Already matches' THEN 1 END),
           @FromCustomerReference = COUNT_BIG(CASE WHEN SourceField = 'Legacy Customer Reference'
                        AND Disposition IN ('Ready', 'Already matches') THEN 1 END),
           @FromParsedDescription = COUNT_BIG(CASE WHEN SourceField = 'Work order from Legacy Job Description'
                        AND Disposition IN ('Ready', 'Already matches') THEN 1 END),
           @WithoutWorkOrder = COUNT_BIG(CASE WHEN Disposition = 'No recognized work order in legacy job description' THEN 1 END),
           @WithMultipleWorkOrders = COUNT_BIG(CASE WHEN Disposition = 'Multiple work orders in legacy job description' THEN 1 END),
           @JobRedirects = COUNT_BIG(CASE WHEN Disposition = 'Description points to another legacy job' THEN 1 END)
    FROM #OwnerJobNoPlan;

    SET @Held = @WithoutWorkOrder + @WithMultipleWorkOrders + @JobRedirects;

    DECLARE @MatchesReviewedBatch bit = CASE
        WHEN @FromCustomerReference = @ExpectedFromCustomerReference
         AND @FromParsedDescription = @ExpectedFromParsedDescription
         AND @WithoutWorkOrder = @ExpectedWithoutWorkOrder
         AND @WithMultipleWorkOrders = @ExpectedWithMultipleWorkOrders
         AND @JobRedirects = @ExpectedJobRedirects
         AND @Ready + @AlreadyMatches + @Held = @ExpectedTickets THEN 1 ELSE 0 END;

    SELECT '01 Owner Job No plan' AS ResultSet, @Apply AS ApplyMode, @JCCo AS JCCo, @RunID AS RunID,
           @ExpectedTickets AS JournaledTickets, @Ready AS ReadyToUpdate, @AlreadyMatches AS AlreadyMatches,
           @FromCustomerReference AS UsingCustomerReference, @FromParsedDescription AS UsingParsedJobDescription,
           @WithoutWorkOrder AS HeldWithoutWorkOrder, @WithMultipleWorkOrders AS HeldForMultipleWorkOrders,
           @JobRedirects AS HeldForJobRedirect, @Held AS HeldForSourceReview,
           @ExpectedTickets - @Ready - @AlreadyMatches - @Held AS OtherHeld,
           @MatchesReviewedBatch AS MatchesReviewedBatch;

    SELECT '02 Proposed or held ticket values' AS ResultSet, TicketKeyID, FieldTicket, DestinationContract,
           TicketStatus, CustomerPO, LegacyJCCo, LegacyJob, LegacyContract, LegacyCustomerReference,
           LegacyJobDescription, WorkOrdersInDescription, SourceField,
           CurrentOwnerJobNo, ProposedOwnerJobNo, ProposedBytes, Disposition
    FROM #OwnerJobNoPlan
    ORDER BY CASE WHEN Disposition IN ('Ready', 'Already matches') THEN 1 ELSE 0 END,
             DestinationContract, FieldTicket;

    IF @Apply = 0 RETURN;

    IF @MatchesReviewedBatch = 0
        THROW 51306, 'The planned rows differ from the reviewed batch. Review the results before applying.', 1;

    IF @Ready = 0
    BEGIN
        COMMIT TRANSACTION;
        SELECT '03 Owner Job No update committed' AS ResultSet, @RunID AS RunID, @JCCo AS JCCo,
               @Ready AS UpdatedTickets, @AlreadyMatches AS AlreadyMatches, @Held AS HeldTickets;
        RETURN;
    END;

    CREATE TABLE #OwnerJobNoUpdated (TicketKeyID bigint NOT NULL PRIMARY KEY);

    UPDATE ticket SET OwnerJobNo = candidate.ProposedOwnerJobNo
    OUTPUT inserted.KeyID INTO #OwnerJobNoUpdated (TicketKeyID)
    FROM dbo.vJCFT AS ticket
    JOIN #OwnerJobNoPlan AS candidate ON candidate.TicketKeyID = ticket.KeyID
        AND candidate.FieldTicket = ticket.FieldTicket
    JOIN dbo.JFFieldTicketLoadJournal AS journal ON journal.RunID = @RunID
        AND journal.JCCo = @JCCo AND journal.EntryType = 'T' AND journal.KeyID = ticket.KeyID
        AND journal.PostHash = candidate.BeforeHash
    WHERE ticket.JCCo = @JCCo AND candidate.Disposition = 'Ready'
      AND NULLIF(LTRIM(RTRIM(ticket.OwnerJobNo)), '') IS NULL
      AND journal.PostHash = HASHBYTES('SHA2_256',
          (SELECT ticket.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER));

    IF (SELECT COUNT_BIG(*) FROM #OwnerJobNoUpdated) <> @Ready
        THROW 51307, 'Some planned tickets changed before the update. The transaction will roll back.', 1;

    /* Verify the exact value and check that the rest of each ticket is identical. */
    SELECT updated.TicketKeyID, HASHBYTES('SHA2_256', fingerprint.TicketJson) AS AfterHash
    INTO #OwnerJobNoVerified
    FROM #OwnerJobNoUpdated AS updated
    JOIN #OwnerJobNoPlan AS candidate ON candidate.TicketKeyID = updated.TicketKeyID
    JOIN dbo.vJCFT AS ticket ON ticket.KeyID = updated.TicketKeyID
        AND ticket.JCCo = @JCCo AND ticket.FieldTicket = candidate.FieldTicket
    CROSS APPLY (VALUES (
        (SELECT ticket.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)
    )) AS fingerprint (TicketJson)
    WHERE CONVERT(varbinary(30), ticket.OwnerJobNo) = CONVERT(varbinary(30), candidate.ProposedOwnerJobNo)
      AND HASHBYTES('SHA2_256', JSON_MODIFY(fingerprint.TicketJson, '$.OwnerJobNo', N'')) = candidate.NonOwnerJobNoHash;

    IF (SELECT COUNT_BIG(*) FROM #OwnerJobNoVerified) <> @Ready
        THROW 51308, 'Ticket reconciliation failed. The transaction will roll back.', 1;

    /* Keep the original RunID usable with script 04 after this approved edit. */
    UPDATE journal SET PostHash = verified.AfterHash
    FROM dbo.JFFieldTicketLoadJournal AS journal
    JOIN #OwnerJobNoVerified AS verified ON verified.TicketKeyID = journal.KeyID
    JOIN #OwnerJobNoPlan AS candidate ON candidate.TicketKeyID = verified.TicketKeyID
    WHERE journal.RunID = @RunID AND journal.JCCo = @JCCo AND journal.EntryType = 'T'
      AND journal.PostHash = candidate.BeforeHash;

    IF @@ROWCOUNT <> @Ready
        THROW 51309, 'The rollback journal changed during the update. The transaction will roll back.', 1;

    COMMIT TRANSACTION;

    SELECT '03 Owner Job No update committed' AS ResultSet, @RunID AS RunID, @JCCo AS JCCo,
           @Ready AS UpdatedTickets, @AlreadyMatches AS AlreadyMatches, @Held AS HeldTickets;
END TRY
BEGIN CATCH
    IF @Apply = 1 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
