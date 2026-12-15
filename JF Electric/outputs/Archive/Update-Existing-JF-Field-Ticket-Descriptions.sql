/*
    Update existing JF Electric Field Ticket descriptions | Viewpoint

    Defaults to the Company 230 Mock 4 run on DNBY. The preview shows the
    current description and the proposed legacy job number – legacy job
    description for both billed and unbilled tickets from that run.

    Review the preview with @Apply = 0. To apply the reviewed batch, run
    the entire script with @Apply = 1. The description update and the
    refresh of the existing rollback journal fingerprints are atomic.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET LOCK_TIMEOUT 15000;

DECLARE @Apply bit = 0;
DECLARE @TargetJCCo tinyint = 230;
DECLARE @RunID uniqueidentifier = '06c9d566-5966-4628-93f4-bbe685f6761b';
DECLARE @LoadMarker varchar(40) = 'JF Electric Field Ticket load/';
DECLARE @DescriptionDash varchar(3) = CONVERT(varchar(3), NCHAR(8211));
DECLARE @DescriptionBytes smallint;

IF DB_NAME() <> N'Viewpoint'
    THROW 51501, 'Select the Viewpoint database for the journaled load.', 1;

IF @Apply = 1 AND @@TRANCOUNT <> 0
    THROW 51502, 'Run apply mode in a fresh SSMS connection.', 1;

IF OBJECT_ID(N'dbo.JFFieldTicketLoadJournal', N'U') IS NULL
    THROW 51503, 'The Field Ticket load journal was not found.', 1;

SELECT @DescriptionBytes = max_length
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.vJCFT') AND name = N'Description' AND system_type_id = 167;

IF ISNULL(@DescriptionBytes, 0) <= 0 OR CONVERT(nvarchar(3), @DescriptionDash) <> NCHAR(8211)
    THROW 51504, 'Verify the Vista Field Ticket description width and encoding.', 1;

DROP TABLE IF EXISTS #DescriptionPlan, #DescriptionsUpdated, #DescriptionsVerified;

BEGIN TRY
    IF @Apply = 1
    BEGIN
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        EXEC @LockResult = sys.sp_getapplock @Resource = 'JF Electric Field Ticket load',
            @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0
            THROW 51505, 'Could not lock the Field Ticket load and rollback.', 1;
    END;

    DECLARE @ExpectedTickets bigint;
    SELECT @ExpectedTickets = ExpectedTickets
    FROM dbo.JFFieldTicketLoadJournal
    WHERE RunID = @RunID AND JCCo = @TargetJCCo AND EntryType = 'R'
      AND KeyID = 0 AND RolledBackAt IS NULL;

    IF ISNULL(@ExpectedTickets, 0) <= 0
        THROW 51506, 'An active journaled load was not found for the selected company and RunID.', 1;

    SELECT journal.KeyID AS TicketKeyID, journal.TicketNumber AS FieldTicket,
           RTRIM(ticket.Contract) AS DestinationContract, ticket.Status AS TicketStatus,
           ticket.CustomerPO, ticket.OwnerJobNo, ticket.Description AS CurrentDescription,
           job.JCCo AS LegacyJCCo, RTRIM(job.Job) COLLATE DATABASE_DEFAULT AS LegacyJob,
           source.LegacyJobDescription, proposed.ProposedDescription,
           journal.PostHash AS BeforeHash,
           HASHBYTES('SHA2_256', JSON_MODIFY(fingerprint.TicketJson, '$.Description', N'')) AS OtherFieldsHash,
           CASE
               WHEN ticket.KeyID IS NULL THEN 'Ticket missing'
               WHEN journal.PostHash IS NULL OR journal.PostHash <> HASHBYTES('SHA2_256', fingerprint.TicketJson)
                   THEN 'Ticket changed since journal'
               WHEN job.KeyID IS NULL THEN 'Legacy job not resolved'
               WHEN proposed.ProposedDescription IS NULL THEN 'Legacy job description is blank'
               WHEN DATALENGTH(proposed.ProposedDescription) > @DescriptionBytes THEN 'Description exceeds the Vista field width'
               WHEN CONVERT(varbinary(max), ticket.Description) = CONVERT(varbinary(max), proposed.ProposedDescription)
                   THEN 'Already matches'
               ELSE 'Ready'
           END AS Disposition
    INTO #DescriptionPlan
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
    CROSS APPLY (
        VALUES (NULLIF(LTRIM(RTRIM(job.Description)), '') COLLATE DATABASE_DEFAULT)
    ) AS source (LegacyJobDescription)
    CROSS APPLY (
        VALUES (CASE WHEN job.KeyID IS NOT NULL AND source.LegacyJobDescription IS NOT NULL
                     THEN CONCAT(RTRIM(job.Job) COLLATE DATABASE_DEFAULT, ' ', @DescriptionDash, ' ',
                                 source.LegacyJobDescription) END)
    ) AS proposed (ProposedDescription)
    WHERE journal.RunID = @RunID AND journal.JCCo = @TargetJCCo AND journal.EntryType = 'T';

    IF (SELECT COUNT_BIG(*) FROM #DescriptionPlan) <> @ExpectedTickets
        THROW 51507, 'The ticket plan does not reconcile to the load journal.', 1;

    CREATE UNIQUE CLUSTERED INDEX IX_DescriptionPlan_TicketKeyID ON #DescriptionPlan (TicketKeyID);

    DECLARE @Ready bigint, @AlreadyMatches bigint, @Held bigint;
    SELECT @Ready = COUNT_BIG(CASE WHEN Disposition = 'Ready' THEN 1 END),
           @AlreadyMatches = COUNT_BIG(CASE WHEN Disposition = 'Already matches' THEN 1 END),
           @Held = COUNT_BIG(CASE WHEN Disposition NOT IN ('Ready', 'Already matches') THEN 1 END)
    FROM #DescriptionPlan;

    SELECT '01 Description update summary' AS ResultSet, @Apply AS ApplyMode, @TargetJCCo AS JCCo,
           @RunID AS RunID, @ExpectedTickets AS JournaledTickets, @Ready AS ReadyToUpdate,
           @AlreadyMatches AS AlreadyMatches, @Held AS Held;

    SELECT '02 Proposed ticket descriptions' AS ResultSet, TicketKeyID, FieldTicket, DestinationContract,
           TicketStatus, CustomerPO, OwnerJobNo, LegacyJCCo, LegacyJob,
           LegacyJobDescription, CurrentDescription, ProposedDescription, Disposition
    FROM #DescriptionPlan
    ORDER BY CASE WHEN Disposition IN ('Ready', 'Already matches') THEN 1 ELSE 0 END,
             DestinationContract, FieldTicket;

    IF ISNULL(@Apply, 0) = 0 RETURN;
    IF @Held <> 0
        THROW 51508, 'Resolve the held tickets before applying the full description update.', 1;

    CREATE TABLE #DescriptionsUpdated (TicketKeyID bigint NOT NULL PRIMARY KEY);

    UPDATE ticket SET Description = planned.ProposedDescription
    OUTPUT inserted.KeyID INTO #DescriptionsUpdated (TicketKeyID)
    FROM dbo.vJCFT AS ticket
    JOIN #DescriptionPlan AS planned ON planned.TicketKeyID = ticket.KeyID
        AND planned.FieldTicket = ticket.FieldTicket
    JOIN dbo.JFFieldTicketLoadJournal AS journal ON journal.RunID = @RunID AND journal.JCCo = @TargetJCCo
        AND journal.EntryType = 'T' AND journal.KeyID = ticket.KeyID
        AND journal.PostHash = planned.BeforeHash
    WHERE ticket.JCCo = @TargetJCCo AND planned.Disposition = 'Ready'
      AND journal.PostHash = HASHBYTES('SHA2_256',
          (SELECT ticket.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER));

    IF (SELECT COUNT_BIG(*) FROM #DescriptionsUpdated) <> @Ready
        THROW 51509, 'Some ticket rows changed before the update. The transaction will roll back.', 1;

    SELECT updated.TicketKeyID, HASHBYTES('SHA2_256', fingerprint.TicketJson) AS AfterHash
    INTO #DescriptionsVerified
    FROM #DescriptionsUpdated AS updated
    JOIN #DescriptionPlan AS planned ON planned.TicketKeyID = updated.TicketKeyID
    JOIN dbo.vJCFT AS ticket ON ticket.KeyID = updated.TicketKeyID
        AND ticket.JCCo = @TargetJCCo AND ticket.FieldTicket = planned.FieldTicket
    CROSS APPLY (VALUES (
        (SELECT ticket.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)
    )) AS fingerprint (TicketJson)
    WHERE CONVERT(varbinary(max), ticket.Description) = CONVERT(varbinary(max), planned.ProposedDescription)
      AND HASHBYTES('SHA2_256', JSON_MODIFY(fingerprint.TicketJson, '$.Description', N'')) = planned.OtherFieldsHash;

    IF (SELECT COUNT_BIG(*) FROM #DescriptionsVerified) <> @Ready
        THROW 51510, 'The updated tickets did not reconcile. The transaction will roll back.', 1;

    UPDATE journal SET PostHash = verified.AfterHash
    FROM dbo.JFFieldTicketLoadJournal AS journal
    JOIN #DescriptionsVerified AS verified ON verified.TicketKeyID = journal.KeyID
    JOIN #DescriptionPlan AS planned ON planned.TicketKeyID = verified.TicketKeyID
    WHERE journal.RunID = @RunID AND journal.JCCo = @TargetJCCo AND journal.EntryType = 'T'
      AND journal.PostHash = planned.BeforeHash;

    IF @@ROWCOUNT <> @Ready
        THROW 51511, 'The rollback journal changed during the update. The transaction will roll back.', 1;

    COMMIT TRANSACTION;

    SELECT '03 Description update committed' AS ResultSet, @RunID AS RunID, @TargetJCCo AS JCCo,
           @Ready AS UpdatedTickets, @AlreadyMatches AS AlreadyMatches;
END TRY
BEGIN CATCH
    IF @Apply = 1 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
