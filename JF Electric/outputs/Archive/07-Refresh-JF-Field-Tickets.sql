/*
    JF Electric | Full Field Ticket refresh | DNBY Viewpoint | company 230

    Run the entire script from SSMS. Preview is read-only. The script rebuilds
    all eligible groups from the current conversion snapshot and cross-references.
    Review the complete results after the final source and destination refresh.

    For a clean destination, leave @PriorRunID NULL. If replacing an existing
    migration, preview can find a single active journal. Enter that exact RunID
    for apply. Operational Field Tickets outside the migration stay in place.
    Apply requires the PlanHash from the approved preview. Review blank POs,
    new PO rows, absent legacy contracts, and tickets with blank Owner Job No.

    The replacement and new load share one transaction. A prior journal blocker,
    incomplete mapped group, or reconciliation failure prevents the commit.
    Script 04 uses the new RunID if the completed replacement must be undone.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET LOCK_TIMEOUT 15000;

DECLARE @Apply bit = 0;
DECLARE @PriorRunID uniqueidentifier = NULL;
DECLARE @ApprovedPlanHash varbinary(32) = NULL;
DECLARE @FinalizeHistorical bit = 1;
DECLARE @TargetJCCo tinyint = 230;
DECLARE @MarkerPrefix varchar(40) = 'JF Electric Field Ticket load/';
DECLARE @DescriptionDelimiters varchar(40) = CHAR(9) + CHAR(10) + CHAR(13) + '.,;:()[]{}#&+!?"''-\';
DECLARE @RunID uniqueidentifier = NEWID();
DECLARE @NextTicketBefore int;

IF DB_NAME() <> N'Viewpoint' THROW 51402, 'Select the Viewpoint database for the cutover.', 1;
IF @TargetJCCo <> 230 THROW 51414, 'This cutover script is scoped to company 230.', 1;
IF @@TRANCOUNT <> 0 THROW 51403, 'Run the refresh in a fresh SSMS connection.', 1;
IF @Apply = 1 AND @ApprovedPlanHash IS NULL
    THROW 51404, 'Copy PlanHash from the approved read-only preview before applying.', 1;

DROP TABLE IF EXISTS #Candidates, #Flagged, #Historical, #HistoryCandidates, #HistoryCoverage;
DROP TABLE IF EXISTS #HistoryFlagged, #HistoryPhaseMap, #HistoryPreviewCost, #JFFTCheck, #JFFTCost;
DROP TABLE IF EXISTS #JFFTCostInput, #JFFTCostTypeMap, #JFFTIssue, #JFFTOwnerJobNo, #JFFTPO;
DROP TABLE IF EXISTS #JFFTPOSelection, #JFFTTicket, #JFFTTicketSelection, #JFFTWork, #JobPhaseMap;
DROP TABLE IF EXISTS #Pairs, #PreviewGroups, #PreviewUniqueCosts, #Unbilled, #JFUndo;
DROP TABLE IF EXISTS #JFUndoIssue, #JFActiveRuns, #JFRefreshMissingContracts;

CREATE TABLE #JFActiveRuns (RunID uniqueidentifier PRIMARY KEY);
CREATE TABLE #JFUndo (
    EntryType char(1) NOT NULL,
    KeyID bigint NOT NULL,
    JCCo tinyint NOT NULL,
    TicketKeyID bigint NULL,
    TicketNumber int NULL,
    PriorTicketKeyID bigint NULL,
    PostHash varbinary(32) NULL,
    CostBeforeHash varbinary(32) NULL,
    BillReferenceHash varbinary(32) NULL,
    PRIMARY KEY (EntryType, KeyID)
);
CREATE TABLE #JFUndoIssue (Reason varchar(150) NOT NULL, Entity varchar(15) NOT NULL, KeyID bigint NULL);

DECLARE @UndoRows bigint, @UndoJCCo tinyint, @PriorNext int, @LoadedNext int, @CurrentNext int, @AfterMaxKey bigint,
        @ExpectedPOs bigint, @ExpectedTickets bigint, @ExpectedCosts bigint, @LoadedAt datetime2(3);

BEGIN TRY
    IF @Apply = 1
    BEGIN
        BEGIN TRANSACTION;
        DECLARE @LockResult int, @LockRows bigint;
        EXEC @LockResult = sys.sp_getapplock @Resource = 'JF Electric Field Ticket load',
            @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0 THROW 51405, 'Could not lock the Field Ticket load and rollback.', 1;
        SELECT @LockRows = COUNT_BIG(*) FROM dbo.bJCCO WITH (UPDLOCK,HOLDLOCK) WHERE JCCo = @TargetJCCo;
        IF @LockRows <> 1 THROW 51406, 'The destination company is missing or ambiguous.', 1;
    END;

    IF OBJECT_ID(N'dbo.JFFieldTicketLoadJournal', 'U') IS NOT NULL
        INSERT #JFActiveRuns (RunID)
        SELECT RunID FROM dbo.JFFieldTicketLoadJournal
        WHERE EntryType = 'R' AND KeyID = 0 AND JCCo = @TargetJCCo AND RolledBackAt IS NULL;

    SELECT '01 Active migration runs' AS ResultSet, @TargetJCCo AS JCCo, RunID FROM #JFActiveRuns;
    IF (SELECT COUNT_BIG(*) FROM #JFActiveRuns) > 1
        THROW 51407, 'Multiple active migration runs require review before replacement.', 1;
    IF @PriorRunID IS NULL AND EXISTS (SELECT 1 FROM #JFActiveRuns)
    BEGIN
        IF @Apply = 1 THROW 51408, 'Enter the exact prior RunID to authorize replacing its tickets.', 1;
        SELECT @PriorRunID = RunID FROM #JFActiveRuns;
    END;
    IF @PriorRunID IS NOT NULL AND NOT EXISTS (SELECT 1 FROM #JFActiveRuns WHERE RunID = @PriorRunID)
        THROW 51409, 'The selected prior RunID is not active in company 230.', 1;

    IF @PriorRunID IS NOT NULL
    BEGIN
        SELECT @UndoJCCo = JCCo, @PriorNext = PriorNextNumber, @LoadedNext = AfterNextNumber,
               @AfterMaxKey = AfterMaxTicketKeyID, @LoadedAt = RecordedAt,
               @ExpectedPOs = ExpectedPOs, @ExpectedTickets = ExpectedTickets, @ExpectedCosts = ExpectedCosts
        FROM dbo.JFFieldTicketLoadJournal
        WHERE RunID = @PriorRunID AND EntryType = 'R' AND KeyID = 0 AND RolledBackAt IS NULL;


        IF @UndoJCCo <> @TargetJCCo OR @UndoJCCo IS NULL
            THROW 51401, 'The selected prior run is not active in the destination company.', 1;

        INSERT #JFUndo (EntryType, KeyID, JCCo, TicketKeyID, TicketNumber, PriorTicketKeyID,
                       PostHash, CostBeforeHash, BillReferenceHash)
        SELECT EntryType, KeyID, JCCo, TicketKeyID, TicketNumber, PriorTicketKeyID,
               PostHash, CostBeforeHash, BillReferenceHash
        FROM dbo.JFFieldTicketLoadJournal
        WHERE RunID = @PriorRunID AND EntryType IN ('T','P','C');

        IF @Apply = 1
        BEGIN
            SELECT @CurrentNext = NextFieldTicket FROM dbo.bJCCO WITH (UPDLOCK,HOLDLOCK) WHERE JCCo = @UndoJCCo;
            SELECT @UndoRows = COUNT_BIG(*) FROM dbo.vJCFT AS f WITH (UPDLOCK,HOLDLOCK)
                JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID;
            SELECT @UndoRows = COUNT_BIG(*) FROM dbo.vJCCMPO AS p WITH (UPDLOCK,HOLDLOCK)
                JOIN #JFUndo AS u ON u.EntryType = 'P' AND u.KeyID = p.KeyID;
            SELECT @UndoRows = COUNT_BIG(*) FROM dbo.bJCCD AS c WITH (UPDLOCK,HOLDLOCK)
                JOIN #JFUndo AS u ON u.EntryType = 'C' AND u.KeyID = c.KeyID;
        END
        ELSE
            SELECT @CurrentNext = NextFieldTicket FROM dbo.bJCCO WHERE JCCo = @UndoJCCo;

        IF NOT EXISTS (SELECT 1 FROM dbo.bJCCO WHERE JCCo = @UndoJCCo)
            INSERT #JFUndoIssue VALUES ('The company from the load run is missing', 'Company', @UndoJCCo);

        IF @ExpectedPOs IS NULL OR @ExpectedTickets IS NULL OR @ExpectedCosts IS NULL
            OR @ExpectedPOs <> (SELECT COUNT_BIG(*) FROM #JFUndo WHERE EntryType = 'P')
            OR @ExpectedTickets <> (SELECT COUNT_BIG(*) FROM #JFUndo WHERE EntryType = 'T')
            OR @ExpectedCosts <> (SELECT COUNT_BIG(*) FROM #JFUndo WHERE EntryType = 'C')
            OR EXISTS (SELECT 1 FROM #JFUndo WHERE JCCo <> @UndoJCCo OR PostHash IS NULL
                          OR (EntryType = 'T' AND (TicketNumber IS NULL OR TicketNumber < 1)))
            INSERT #JFUndoIssue VALUES ('Journal row counts or fingerprints are incomplete', 'Run', NULL);

        INSERT #JFUndoIssue
        SELECT 'Ticket is missing, edited or has changed status', 'Ticket', u.KeyID
        FROM #JFUndo AS u LEFT JOIN dbo.vJCFT AS f ON f.KeyID = u.KeyID
        WHERE u.EntryType = 'T' AND (f.KeyID IS NULL OR f.JCCo <> @UndoJCCo OR f.FieldTicket <> u.TicketNumber
            OR ISNULL(f.Status,'') NOT IN ('O','B')
            OR u.PostHash <> HASHBYTES('SHA2_256',
                (SELECT f.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)));

        INSERT #JFUndoIssue
        SELECT 'Cost is missing, edited, billed after load or on a different ticket', 'Cost', u.KeyID
        FROM #JFUndo AS u LEFT JOIN dbo.bJCCD AS c ON c.KeyID = u.KeyID
        WHERE u.EntryType = 'C' AND (c.KeyID IS NULL OR c.JCCo <> @UndoJCCo OR c.JCFTKeyID IS NULL
            OR u.TicketKeyID IS NULL OR c.JCFTKeyID <> u.TicketKeyID OR u.PriorTicketKeyID IS NOT NULL
            OR u.CostBeforeHash IS NULL
            OR NOT EXISTS (SELECT 1 FROM #JFUndo AS t WHERE t.EntryType = 'T' AND t.KeyID = u.TicketKeyID)
            OR u.PostHash <> HASHBYTES('SHA2_256',
                (SELECT c.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)));

        INSERT #JFUndoIssue
        SELECT DISTINCT 'An additional JCCD cost now uses the ticket', 'Ticket', t.KeyID
        FROM #JFUndo AS t JOIN dbo.bJCCD AS c WITH (HOLDLOCK) ON c.JCFTKeyID = t.KeyID
        WHERE t.EntryType = 'T'
          AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'C' AND u.KeyID = c.KeyID AND u.TicketKeyID = t.KeyID);

        INSERT #JFUndoIssue
        SELECT 'PO is missing, was edited or its JB references changed', 'PO', u.KeyID
        FROM #JFUndo AS u LEFT JOIN dbo.vJCCMPO AS p ON p.KeyID = u.KeyID
        WHERE u.EntryType = 'P' AND (p.KeyID IS NULL OR p.JCCo <> @UndoJCCo OR u.BillReferenceHash IS NULL
           OR u.PostHash <> HASHBYTES('SHA2_256',(SELECT p.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER))
           OR u.BillReferenceHash <> HASHBYTES('SHA2_256',COALESCE((
               SELECT b.KeyID FROM dbo.bJBIN AS b WITH (HOLDLOCK)
               WHERE b.JBCo = p.JCCo AND b.Contract = p.Contract AND b.CustomerReference = p.CustomerPO
               ORDER BY b.KeyID FOR JSON PATH), N'[]')));

        INSERT #JFUndoIssue
        SELECT DISTINCT 'A ticket outside this run uses the PO', 'PO', p.KeyID
        FROM #JFUndo AS u
        JOIN dbo.vJCCMPO AS p ON p.KeyID = u.KeyID
        JOIN dbo.vJCFT AS f WITH (HOLDLOCK) ON f.JCCo = p.JCCo AND f.Contract = p.Contract AND f.CustomerPO = p.CustomerPO
        WHERE u.EntryType = 'P'
          AND NOT EXISTS (SELECT 1 FROM #JFUndo AS t WHERE t.EntryType = 'T' AND t.KeyID = f.KeyID);

        IF EXISTS (
            SELECT 1 FROM sys.foreign_keys
            WHERE referenced_object_id IN (OBJECT_ID('dbo.vJCFT'),OBJECT_ID('dbo.vJCCMPO'))
              AND is_disabled = 0 AND delete_referential_action <> 0
        )
            INSERT #JFUndoIssue VALUES ('A referential delete action requires review before rollback', 'Run', NULL);

        -- Look for operational references without relying on a delete failure.
        DECLARE @Reference TABLE (
            TableName sysname PRIMARY KEY, CompanyColumn sysname NULL, UsesKey bit NOT NULL
        );
        INSERT @Reference VALUES
            ('bAPJC',NULL,1),('bEMJC',NULL,1),('bINCJ',NULL,1),('bINJC',NULL,1),('bPORJ',NULL,1),('bPRJC',NULL,1),
            ('HFFS_MobileFieldTicketIdMapping',NULL,1),
            ('bAPLB','JCCo',0),('bAPTL','JCCo',0),('bAPUL','JCCo',0),
            ('bEMBF','JCCo',0),('bEMRD','JCCo',0),('bINIB','Co',0),('bINMI','JCCo',0),
            ('bJCCB','Co',0),('bJCPP','Co',0),('bPMMF','PMCo',0),
            ('bPOIB','JCCo',0),('bPOIT','JCCo',0),('bPRTB','JCCo',0),('bPRTH','JCCo',0),
            ('bRQRL','JCCo',0),('vPOItemLine','JCCo',0),('vPOPendingPurchaseOrderItem','JCCo',0);

        IF EXISTS (SELECT 1 FROM #JFUndo WHERE EntryType = 'T')
        BEGIN
            DECLARE @TableName sysname, @CompanyColumn sysname, @UsesKey bit, @Qualified nvarchar(260),
                    @Predicate nvarchar(500), @ReadSQL nvarchar(max);
            DECLARE referencesCursor CURSOR LOCAL FAST_FORWARD FOR
                SELECT TableName, CompanyColumn, UsesKey FROM @Reference;
            OPEN referencesCursor;
            FETCH NEXT FROM referencesCursor INTO @TableName, @CompanyColumn, @UsesKey;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                SET @Qualified = N'dbo.' + QUOTENAME(@TableName);
                IF (@UsesKey = 1 AND COL_LENGTH(@Qualified,'JCFTKeyID') IS NULL)
                   OR (@UsesKey = 0 AND (COL_LENGTH(@Qualified,@CompanyColumn) IS NULL
                                         OR COL_LENGTH(@Qualified,'FieldTicket') IS NULL))
                    INSERT #JFUndoIssue VALUES (CONCAT('Operational reference could not be checked in ', @TableName), 'Run', NULL);
                ELSE
                BEGIN
                    SET @Predicate = CASE WHEN @UsesKey = 1 THEN N'r.JCFTKeyID = t.KeyID'
                        ELSE N'r.' + QUOTENAME(@CompanyColumn) + N' = @co AND (r.FieldTicket = t.TicketNumber'
                            + CASE WHEN COL_LENGTH(@Qualified,'OldFieldTicket') IS NOT NULL
                                   THEN N' OR r.OldFieldTicket = t.TicketNumber' ELSE N'' END + N')' END;
                    SET @ReadSQL = N'INSERT #JFUndoIssue
                        SELECT CONCAT(''An operational reference exists in '', @tbl), ''Ticket'', t.KeyID
                        FROM #JFUndo AS t WHERE t.EntryType = ''T'' AND EXISTS (
                            SELECT 1 FROM ' + @Qualified + N' AS r WITH (HOLDLOCK) WHERE ' + @Predicate + N');';
                    EXEC sys.sp_executesql @ReadSQL, N'@co tinyint, @tbl sysname', @co = @UndoJCCo, @tbl = @TableName;
                END;
                FETCH NEXT FROM referencesCursor INTO @TableName, @CompanyColumn, @UsesKey;
            END;
            CLOSE referencesCursor;
            DEALLOCATE referencesCursor;
        END;

        DECLARE @RestoreCounter bit = CASE
            WHEN @PriorNext <> @LoadedNext OR (@PriorNext IS NULL AND @LoadedNext IS NOT NULL)
                OR (@PriorNext IS NOT NULL AND @LoadedNext IS NULL) THEN 1 ELSE 0 END;
        IF @RestoreCounter = 1 AND (
            NOT EXISTS (SELECT @CurrentNext INTERSECT SELECT @LoadedNext)
            OR @AfterMaxKey IS NULL
            OR EXISTS (SELECT 1 FROM dbo.vJCFT WITH (HOLDLOCK) WHERE JCCo = @UndoJCCo AND KeyID > @AfterMaxKey)
            OR EXISTS (SELECT 1 FROM dbo.JFFieldTicketLoadJournal
                       WHERE EntryType = 'R' AND JCCo = @UndoJCCo AND RunID <> @PriorRunID
                         AND RolledBackAt IS NULL AND RecordedAt > @LoadedAt
                         AND (PriorNextNumber <> AfterNextNumber
                              OR (PriorNextNumber IS NULL AND AfterNextNumber IS NOT NULL)
                              OR (PriorNextNumber IS NOT NULL AND AfterNextNumber IS NULL)))
        )
            INSERT #JFUndoIssue VALUES ('Ticket numbering changed after this load', 'Company', @UndoJCCo);

        SELECT '02 Prior run checks' AS ResultSet, @PriorRunID AS RunID, @UndoJCCo AS JCCo,
               @ExpectedCosts AS CostLinks, @ExpectedTickets AS Tickets, @ExpectedPOs AS CustomerPOs,
               @RestoreCounter AS RestoreTicketNumberSetting,
               (SELECT COUNT_BIG(*) FROM #JFUndoIssue) AS BlockingIssues;
        SELECT '03 Prior run blockers' AS ResultSet, * FROM #JFUndoIssue ORDER BY Entity, KeyID, Reason;
    END;

    IF EXISTS (
        SELECT 1 FROM dbo.vJCFT AS f
        WHERE f.JCCo = @TargetJCCo AND f.Notes LIKE @MarkerPrefix + '%'
          AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'T' AND u.KeyID = f.KeyID)
    )
        INSERT #JFUndoIssue VALUES ('A migration ticket is outside the selected journal', 'Run', NULL);
    IF EXISTS (SELECT 1 FROM #JFUndoIssue)
    BEGIN
        SELECT '04 Refresh blockers' AS ResultSet, * FROM #JFUndoIssue ORDER BY Entity, KeyID, Reason;
        IF @Apply = 1 THROW 51410, 'The prior run cannot be safely replaced.', 1;
        RETURN;
    END;

CREATE TABLE #JFFTPO (
    Contract varchar(10) COLLATE DATABASE_DEFAULT NOT NULL,
    CustomerPO varchar(30) COLLATE DATABASE_DEFAULT NOT NULL,
    Description varchar(60) COLLATE DATABASE_DEFAULT NULL,
    LimitAmt numeric(19,2) NULL,
    SeparateInvoiceYN char(1) COLLATE DATABASE_DEFAULT NOT NULL CHECK (SeparateInvoiceYN IN ('Y','N')),
    PRIMARY KEY (Contract, CustomerPO)
);
CREATE TABLE #JFFTTicket (
    GroupCode varchar(80) COLLATE DATABASE_DEFAULT PRIMARY KEY CHECK (LEN(LTRIM(RTRIM(GroupCode))) > 0),
    Contract varchar(10) COLLATE DATABASE_DEFAULT NOT NULL,
    TicketJob varchar(10) COLLATE DATABASE_DEFAULT NULL,
    CustomerPO varchar(30) COLLATE DATABASE_DEFAULT NULL,
    Bucket char(1) COLLATE DATABASE_DEFAULT NOT NULL CHECK (Bucket IN ('B','U')),
    BillMonth smalldatetime NULL,
    BillNumber int NULL,
    Description varchar(255) COLLATE DATABASE_DEFAULT NOT NULL,
    ExpectedCostRows int NOT NULL CHECK (ExpectedCostRows > 0),
    AllowPOOverride bit NOT NULL DEFAULT (0),
    CHECK ((Bucket = 'B' AND BillMonth IS NOT NULL AND BillNumber > 0 AND BillNumber IS NOT NULL)
        OR (Bucket = 'U' AND BillMonth IS NULL AND BillNumber IS NULL))
);
CREATE TABLE #JFFTCostInput (
    LegacyCostKeyID bigint NOT NULL,
    TargetCostKeyID bigint NOT NULL,
    GroupCode varchar(80) COLLATE DATABASE_DEFAULT NOT NULL
);

/* The cost type cross-reference stores the new phase group before the conversion offset. */
;WITH MappedTypes AS (
    SELECT DISTINCT TRY_CONVERT(int,x.PhaseGroup) AS LegacyPhaseGroup,
           TRY_CONVERT(int,x.CostType) AS LegacyCostType,
           TRY_CONVERT(int,x.[New Phase Group ]) + 200 AS ConvertedPhaseGroup,
           TRY_CONVERT(int,x.[New Cost Type]) AS ConvertedCostType
    FROM dbo.budCrossRefJCCostTypes AS x
)
SELECT LegacyPhaseGroup, LegacyCostType, ConvertedPhaseGroup,
       MIN(ConvertedCostType) AS ConvertedCostType, COUNT_BIG(*) AS MappingCount
INTO #JFFTCostTypeMap
FROM MappedTypes
WHERE LegacyPhaseGroup IS NOT NULL AND LegacyCostType IS NOT NULL
  AND ConvertedPhaseGroup IS NOT NULL AND ConvertedCostType IS NOT NULL
GROUP BY LegacyPhaseGroup, LegacyCostType, ConvertedPhaseGroup;


/*
    Paste approved inputs here. Section 01 reports candidate legacy keys and
    current prerequisites. The destination cost key is from the data pass.
    Put a PO in #JFFTPO only if its limit and separate-invoice choice are known.
    Supply AllowPOOverride = 1 for an explicitly approved blank or changed PO.
    TicketJob is optional. When set, every cost on the group must use that job.

INSERT #JFFTPO (Contract, CustomerPO, Description, LimitAmt, SeparateInvoiceYN) VALUES (...);
INSERT #JFFTTicket (GroupCode, Contract, TicketJob, CustomerPO, Bucket, BillMonth, BillNumber,
                    Description, ExpectedCostRows, AllowPOOverride) VALUES (...);
INSERT #JFFTCostInput (LegacyCostKeyID, TargetCostKeyID, GroupCode) VALUES (...);
*/

SELECT DISTINCT f.OldJCCo, f.OldContract, f.NewContract
INTO #Flagged
FROM dbo.budCrossRefJCContract AS f
WHERE f.FT='Y' AND f.NewJCCo=230;

SELECT DISTINCT c.KeyID AS LegacyKeyID, c.JCCo AS OldJCCo, j.Job COLLATE DATABASE_DEFAULT AS OldJob,
       LTRIM(RTRIM(c.Phase)) COLLATE DATABASE_DEFAULT AS OldPhase, f.OldContract, f.NewContract,
       c.Mth, c.CostTrans, c.PhaseGroup AS OldPhaseGroup, c.CostType, c.ActualCost, c.ActualHours, c.ActualUnits
INTO #Unbilled
FROM #Flagged AS f
JOIN CV_Viewpoint_Source.dbo.bJCCM AS cm ON cm.JCCo=f.OldJCCo AND cm.Contract COLLATE DATABASE_DEFAULT=f.OldContract
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo=cm.JCCo AND j.Contract=cm.Contract
JOIN CV_Viewpoint_Source.dbo.bJBTM AS tm ON tm.JBCo=cm.JCCo AND tm.Template=cm.JBTemplate
JOIN CV_Viewpoint_Source.dbo.bJCCD AS c ON c.JCCo=j.JCCo AND c.Job=j.Job
WHERE cm.DefaultBillType IN ('T','B') AND ISNULL(c.JBBillStatus,'0')='0'
    AND c.JBBillMonth IS NULL AND ISNULL(c.JBBillNumber,0)=0
    AND c.Source IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse','MS Tickets',
                     'IN MatlOrd','AR Receipt','SM WorkOrd',
                     CASE WHEN tm.IncludePOReceipts='Y' THEN 'PO Receipt' END)
    AND NOT EXISTS (SELECT 1 FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
                    WHERE b.JBCo=c.JCCo AND b.JCMonth=c.Mth AND b.JCTrans=c.CostTrans);

SELECT DISTINCT TRY_CONVERT(int,x.OldJCCo) AS OldJCCo,
       LTRIM(RTRIM(x.OldContract)) AS OldContract,LTRIM(RTRIM(x.OldJob)) AS OldJob,LTRIM(RTRIM(x.OldPhase)) AS OldPhase,
       LTRIM(RTRIM(x.NewContract)) AS NewContract,LTRIM(RTRIM(x.NewJob)) AS NewJob,LTRIM(RTRIM(x.NewPhase)) AS NewPhase
INTO #JobPhaseMap
FROM dbo.budCrossRefJCJobCP AS x
JOIN #Flagged AS f ON f.OldJCCo=TRY_CONVERT(int,x.OldJCCo) AND f.OldContract=LTRIM(RTRIM(x.OldContract))
  AND f.NewContract=LTRIM(RTRIM(x.NewContract))
WHERE TRY_CONVERT(int,x.NewJCCo)=230;

SELECT DISTINCT s.LegacyKeyID AS LegacyKeyID, t.KeyID AS DestKeyID
INTO #Candidates
FROM #Unbilled AS s
JOIN #JobPhaseMap AS m ON m.OldJCCo=s.OldJCCo AND m.OldJob=s.OldJob
    AND m.OldContract=s.OldContract AND m.OldPhase=s.OldPhase AND m.NewContract=s.NewContract
JOIN dbo.bJCJM AS j ON j.JCCo=230 AND j.Contract=m.NewContract AND j.Job=m.NewJob
JOIN dbo.bJCCD AS t ON t.JCCo=230 AND t.Job=j.Job AND LTRIM(RTRIM(t.Phase))=m.NewPhase
    AND t.Mth=s.Mth AND t.CostTrans=s.CostTrans
LEFT JOIN #JFFTCostTypeMap AS candidateType ON candidateType.LegacyPhaseGroup=s.OldPhaseGroup
    AND candidateType.LegacyCostType=s.CostType AND candidateType.ConvertedPhaseGroup=t.PhaseGroup
WHERE ISNULL(candidateType.MappingCount,0)<=1
  AND t.CostType=COALESCE(candidateType.ConvertedCostType,s.CostType)
  AND EXISTS (SELECT t.ActualCost,t.ActualHours,t.ActualUnits INTERSECT SELECT s.ActualCost,s.ActualHours,s.ActualUnits);


WITH SourceCount AS (
    SELECT LegacyKeyID, COUNT_BIG(*) AS Candidates FROM #Candidates GROUP BY LegacyKeyID
), TargetCount AS (
    SELECT DestKeyID, COUNT_BIG(*) AS Candidates FROM #Candidates GROUP BY DestKeyID
)
SELECT c.LegacyKeyID, c.DestKeyID, t.Job AS TargetJob
INTO #PreviewUniqueCosts
FROM #Candidates AS c
JOIN SourceCount AS s ON s.LegacyKeyID=c.LegacyKeyID AND s.Candidates=1
JOIN TargetCount AS d ON d.DestKeyID=c.DestKeyID AND d.Candidates=1
JOIN dbo.bJCCD AS t ON t.KeyID=c.DestKeyID AND t.JCCo=230;

SELECT CONCAT('MOCK-U-', s.OldJCCo, '-', RTRIM(s.OldJob), '-', RTRIM(s.NewContract)) AS GroupCode,
       s.OldJCCo, s.OldJob, s.OldContract, s.NewContract,
       CASE WHEN COUNT(DISTINCT p.TargetJob)=1 THEN MIN(p.TargetJob) END AS TicketJob,
       NULLIF(LTRIM(RTRIM(c.udOwnerPO)),'') COLLATE DATABASE_DEFAULT AS LegacyPO,
       COUNT_BIG(*) AS ExpectedRows, COUNT_BIG(p.DestKeyID) AS MatchedRows, COUNT(DISTINCT p.TargetJob) AS MatchedJobs
INTO #PreviewGroups
FROM #Unbilled AS s
JOIN CV_Viewpoint_Source.dbo.bJCCM AS c ON c.JCCo=s.OldJCCo AND c.Contract COLLATE DATABASE_DEFAULT=s.OldContract
LEFT JOIN #PreviewUniqueCosts AS p ON p.LegacyKeyID=s.LegacyKeyID
GROUP BY s.OldJCCo,s.OldJob,s.OldContract,s.NewContract,NULLIF(LTRIM(RTRIM(c.udOwnerPO)),'');

IF EXISTS (SELECT 1 FROM #PreviewGroups WHERE LEN(LegacyPO)>30)
    THROW 51900, 'At least one legacy PO is longer than the load input supports.', 1;

SELECT 'Candidate input coverage' AS ResultSet, COUNT_BIG(*) AS CandidateGroups,
       SUM(ExpectedRows) AS SourceCosts, SUM(MatchedRows) AS MatchedCosts,
       COUNT_BIG(CASE WHEN ExpectedRows=MatchedRows THEN 1 END) AS GroupsWithAllCostsMatched,
       COUNT_BIG(CASE WHEN MatchedRows=0 THEN 1 END) AS GroupsWithNoCostsMatched,
       COUNT_BIG(CASE WHEN ExpectedRows<>MatchedRows THEN 1 END) AS GroupsWithMissingMatches,
       COUNT_BIG(CASE WHEN MatchedJobs>1 THEN 1 END) AS GroupsWithMultipleDestinationJobs
FROM #PreviewGroups;

INSERT #JFFTTicket (GroupCode, Contract, TicketJob, CustomerPO, Bucket, BillMonth, BillNumber,
                     Description, ExpectedCostRows, AllowPOOverride)
SELECT g.GroupCode, g.NewContract, g.TicketJob, g.LegacyPO, 'U', NULL, NULL,
       CONCAT('Unbilled preview for legacy job ', RTRIM(g.OldJob)), g.ExpectedRows, 0
FROM #PreviewGroups AS g;

INSERT #JFFTCostInput (LegacyCostKeyID, TargetCostKeyID, GroupCode)
SELECT p.LegacyKeyID,p.DestKeyID,g.GroupCode
FROM #Unbilled AS s
JOIN #PreviewUniqueCosts AS p ON p.LegacyKeyID=s.LegacyKeyID
JOIN #PreviewGroups AS g ON g.OldJCCo=s.OldJCCo AND g.OldJob=s.OldJob
    AND g.OldContract=s.OldContract AND g.NewContract=s.NewContract;


SET NOCOUNT ON;

SELECT DISTINCT f.OldJCCo, f.OldContract, f.NewContract
INTO #HistoryFlagged
FROM dbo.budCrossRefJCContract AS f
WHERE f.FT='Y' AND f.NewJCCo=230;

SELECT DISTINCT c.KeyID AS LegacyKeyID,c.JCCo AS OldJCCo,j.Job COLLATE DATABASE_DEFAULT AS OldJob,
       LTRIM(RTRIM(c.Phase)) COLLATE DATABASE_DEFAULT AS OldPhase,f.OldContract,f.NewContract,
       c.Mth,c.CostTrans,c.PhaseGroup AS OldPhaseGroup,c.CostType,c.ActualCost,c.ActualHours,c.ActualUnits,h.BillMonth AS LegacyBillMonth,
       h.BillNumber AS LegacyBillNumber
INTO #Historical
FROM #HistoryFlagged AS f
JOIN CV_Viewpoint_Source.dbo.bJCCM AS cm ON cm.JCCo=f.OldJCCo AND cm.Contract COLLATE DATABASE_DEFAULT=f.OldContract
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo=cm.JCCo AND j.Contract=cm.Contract
JOIN CV_Viewpoint_Source.dbo.bJCCD AS c ON c.JCCo=j.JCCo AND c.Job=j.Job
JOIN CV_Viewpoint_Source.dbo.bJBIN AS h ON h.JBCo=c.JCCo AND h.Contract=j.Contract AND h.BillMonth=c.JBBillMonth
    AND h.BillNumber=c.JBBillNumber AND h.BillType IN ('T','B') AND h.ARTrans IS NOT NULL
OUTER APPLY (
    SELECT COUNT_BIG(*) AS BridgeRows, COUNT_BIG(d.KeyID) AS LineMatches
    FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
    LEFT JOIN CV_Viewpoint_Source.dbo.bJBID AS d ON d.JBCo=b.JBCo AND d.BillMonth=b.BillMonth
       AND d.BillNumber=b.BillNumber AND d.Line=b.Line AND d.Seq=b.Seq AND b.BillStatus=1
       AND b.BillMonth=h.BillMonth AND b.BillNumber=h.BillNumber
    WHERE b.JBCo=c.JCCo AND b.JCMonth=c.Mth AND b.JCTrans=c.CostTrans
) AS ev
WHERE c.JBBillStatus='1' AND ev.BridgeRows=1 AND ev.LineMatches=1;
SELECT DISTINCT TRY_CONVERT(int,x.OldJCCo) AS OldJCCo,
       LTRIM(RTRIM(x.OldContract)) AS OldContract,LTRIM(RTRIM(x.OldJob)) AS OldJob,LTRIM(RTRIM(x.OldPhase)) AS OldPhase,
       LTRIM(RTRIM(x.NewContract)) AS NewContract,LTRIM(RTRIM(x.NewJob)) AS NewJob,LTRIM(RTRIM(x.NewPhase)) AS NewPhase
INTO #HistoryPhaseMap
FROM dbo.budCrossRefJCJobCP AS x
JOIN #HistoryFlagged AS f ON f.OldJCCo=TRY_CONVERT(int,x.OldJCCo) AND f.OldContract=LTRIM(RTRIM(x.OldContract))
  AND f.NewContract=LTRIM(RTRIM(x.NewContract))
WHERE TRY_CONVERT(int,x.NewJCCo)=230;

SELECT DISTINCT s.LegacyKeyID AS LegacyKeyID, t.KeyID AS DestKeyID
INTO #HistoryCandidates
FROM #Historical AS s
JOIN #HistoryPhaseMap AS m ON m.OldJCCo=s.OldJCCo AND m.OldJob=s.OldJob
    AND m.OldContract=s.OldContract AND m.OldPhase=s.OldPhase AND m.NewContract=s.NewContract
JOIN dbo.bJCJM AS j ON j.JCCo=230 AND j.Contract=m.NewContract AND j.Job=m.NewJob
JOIN dbo.bJCCD AS t ON t.JCCo=230 AND t.Job=j.Job AND LTRIM(RTRIM(t.Phase))=m.NewPhase
    AND t.Mth=s.Mth AND t.CostTrans=s.CostTrans
LEFT JOIN #JFFTCostTypeMap AS candidateType ON candidateType.LegacyPhaseGroup=s.OldPhaseGroup
    AND candidateType.LegacyCostType=s.CostType AND candidateType.ConvertedPhaseGroup=t.PhaseGroup
WHERE ISNULL(candidateType.MappingCount,0)<=1
  AND t.CostType=COALESCE(candidateType.ConvertedCostType,s.CostType)
  AND EXISTS (SELECT t.ActualCost,t.ActualHours,t.ActualUnits INTERSECT SELECT s.ActualCost,s.ActualHours,s.ActualUnits);

WITH SourceCount AS (
  SELECT LegacyKeyID,COUNT_BIG(*) AS Matches FROM #HistoryCandidates GROUP BY LegacyKeyID
), TargetCount AS (
  SELECT DestKeyID,COUNT_BIG(*) AS Matches FROM #HistoryCandidates GROUP BY DestKeyID
)
SELECT c.LegacyKeyID,c.DestKeyID INTO #Pairs FROM #HistoryCandidates AS c
JOIN SourceCount AS s ON s.LegacyKeyID=c.LegacyKeyID AND s.Matches=1
JOIN TargetCount AS t ON t.DestKeyID=c.DestKeyID AND t.Matches=1;


SELECT s.OldJCCo,s.OldContract,s.OldJob,s.NewContract,s.LegacyBillMonth,s.LegacyBillNumber,
       COUNT_BIG(*) AS SourceCount,
       COUNT_BIG(CASE WHEN d.JBBillMonth IS NOT NULL AND d.JBBillNumber>0 THEN 1 END) AS MappedWithReference
INTO #HistoryCoverage
FROM #Historical AS s
LEFT JOIN #Pairs AS p ON p.LegacyKeyID=s.LegacyKeyID
LEFT JOIN dbo.bJCCD AS d ON d.JCCo=230 AND d.KeyID=p.DestKeyID
GROUP BY s.OldJCCo,s.OldContract,s.OldJob,s.NewContract,s.LegacyBillMonth,s.LegacyBillNumber;

SELECT s.LegacyKeyID,p.DestKeyID,s.NewContract AS Contract,d.Job,d.JBBillMonth AS BillMonth,d.JBBillNumber AS BillNumber,
       NULLIF(LTRIM(RTRIM(c.udOwnerPO)),'') COLLATE DATABASE_DEFAULT AS LegacyPO,
       CONCAT('MOCK-B-',s.OldJCCo,'-',RTRIM(s.OldJob),'-',CONVERT(char(8),s.LegacyBillMonth,112),'-',
              s.LegacyBillNumber,'-',RTRIM(s.NewContract),'-',CONVERT(char(8),d.JBBillMonth,112),'-',d.JBBillNumber) AS GroupCode
INTO #HistoryPreviewCost
FROM #Historical AS s
JOIN #HistoryCoverage AS g ON g.OldJCCo=s.OldJCCo AND g.OldContract=s.OldContract
    AND g.OldJob=s.OldJob AND g.NewContract=s.NewContract AND g.LegacyBillMonth=s.LegacyBillMonth
    AND g.LegacyBillNumber=s.LegacyBillNumber AND g.SourceCount=g.MappedWithReference
JOIN CV_Viewpoint_Source.dbo.bJCCM AS c ON c.JCCo=s.OldJCCo AND c.Contract COLLATE DATABASE_DEFAULT=s.OldContract
JOIN #Pairs AS p ON p.LegacyKeyID=s.LegacyKeyID
JOIN dbo.bJCCD AS d ON d.JCCo=230 AND d.KeyID=p.DestKeyID;

SELECT 'Historical candidate input coverage' AS ResultSet,COUNT_BIG(*) AS SourceJobBillGroups,
       SUM(SourceCount) AS SourceCostRows,
       COUNT_BIG(CASE WHEN SourceCount<>MappedWithReference THEN 1 END) AS GroupsWithIncompleteMatchOrBillReference,
       (SELECT COUNT_BIG(*) FROM #HistoryPreviewCost) AS SubmittedCostRows,
       (SELECT COUNT_BIG(DISTINCT GroupCode) FROM #HistoryPreviewCost) AS SubmittedTicketGroups,
       (SELECT COUNT_BIG(*) FROM #HistoryPreviewCost WHERE LEN(LegacyPO)>30) AS RowsWithOverlengthPO
FROM #HistoryCoverage;

INSERT #JFFTTicket (GroupCode,Contract,TicketJob,CustomerPO,Bucket,BillMonth,BillNumber,Description,ExpectedCostRows,AllowPOOverride)
SELECT GroupCode,Contract,CASE WHEN COUNT(DISTINCT Job)=1 THEN MIN(Job) END,
       CASE WHEN LEN(LegacyPO)<=30 THEN LegacyPO END,'B',BillMonth,BillNumber,
       'Historical Field Ticket preview',COUNT_BIG(*),0
FROM #HistoryPreviewCost
GROUP BY GroupCode,Contract,LegacyPO,BillMonth,BillNumber;

INSERT #JFFTCostInput (LegacyCostKeyID,TargetCostKeyID,GroupCode)
SELECT LegacyKeyID,DestKeyID,GroupCode FROM #HistoryPreviewCost;



/* Rebuild PO inputs from this run's groups and current destination POs. */
DECLARE @POWhitespace varchar(4) = CHAR(9) + CHAR(10) + CHAR(13) + ' ';
UPDATE t
SET t.CustomerPO = cleaned.CustomerPO,
    t.AllowPOOverride = CASE WHEN cleaned.CustomerPO IS NULL
                                  OR DATALENGTH(cleaned.CustomerPO) <> DATALENGTH(t.CustomerPO)
                              THEN 1 ELSE 0 END
FROM #JFFTTicket AS t
CROSS APPLY (SELECT NULLIF(TRIM(@POWhitespace FROM t.CustomerPO),'') AS CustomerPO) AS cleaned;

-- Preserve the confirmed PO correction for this contract and source note.
UPDATE #JFFTTicket SET CustomerPO = 'P3130383', AllowPOOverride = 1
WHERE Contract = '2721004.00' AND CustomerPO = 'Changed to P3130383';

INSERT #JFFTPO (Contract, CustomerPO, Description, LimitAmt, SeparateInvoiceYN)
SELECT DISTINCT t.Contract, t.CustomerPO, NULL, NULL, 'N'
FROM #JFFTTicket AS t
WHERE t.CustomerPO IS NOT NULL
  AND NOT EXISTS (
      SELECT 1 FROM dbo.vJCCMPO AS p
      WHERE p.JCCo = @TargetJCCo AND p.Contract = t.Contract AND p.CustomerPO = t.CustomerPO
        AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'P' AND u.KeyID = p.KeyID)
  );

SELECT f.OldJCCo, f.OldContract, f.NewContract
INTO #JFRefreshMissingContracts
FROM #Flagged AS f
LEFT JOIN CV_Viewpoint_Source.dbo.bJCCM AS c
    ON c.JCCo = f.OldJCCo AND c.Contract COLLATE DATABASE_DEFAULT = f.OldContract
WHERE c.KeyID IS NULL;

SELECT '05 Flagged legacy contracts absent from snapshot' AS ResultSet, *
FROM #JFRefreshMissingContracts ORDER BY OldJCCo, OldContract, NewContract;

SELECT DISTINCT LegacyCostKeyID, TargetCostKeyID, GroupCode
INTO #JFFTCost FROM #JFFTCostInput;


IF NOT EXISTS (SELECT 1 FROM #JFFTTicket)
BEGIN
    IF @Apply = 1 THROW 51411, 'There are no new tickets to replace the prior batch.', 1;
    SELECT '06 No eligible refresh inputs' AS ResultSet, @TargetJCCo AS JCCo;
    RETURN;
END;

CREATE TABLE #JFFTIssue (
    Issue varchar(100) COLLATE DATABASE_DEFAULT NOT NULL,
    GroupCode varchar(80) COLLATE DATABASE_DEFAULT NULL,
    LegacyCostKeyID bigint NULL,
    TargetCostKeyID bigint NULL,
    Contract varchar(10) COLLATE DATABASE_DEFAULT NULL,
    CustomerPO varchar(30) COLLATE DATABASE_DEFAULT NULL
);

    IF @Apply = 1
        SELECT @LockRows = COUNT_BIG(*) FROM dbo.bJCCD AS c WITH (UPDLOCK,HOLDLOCK)
        JOIN #JFFTCost AS input ON input.TargetCostKeyID = c.KeyID;

    SELECT i.*, a.MatchCount, a.KeyID AS TicketKeyID, a.FieldTicket,
           a.TicketContract, a.TicketPO, a.TicketJob AS ExistingTicketJob, a.Status,
           a.BillMonth AS ExistingBillMonth, a.BillNumber AS ExistingBillNumber
    INTO #JFFTWork
    FROM #JFFTTicket AS i
    OUTER APPLY (
        SELECT COUNT_BIG(*) AS MatchCount, MIN(t.KeyID) AS KeyID, MIN(t.FieldTicket) AS FieldTicket,
               MIN(t.Contract) AS TicketContract, MIN(t.CustomerPO) AS TicketPO, MIN(t.TicketJob) AS TicketJob,
               MIN(t.Status) AS Status, MIN(t.JBBillMonth) AS BillMonth, MIN(t.JBBillNumber) AS BillNumber
        FROM dbo.vJCFT AS t
        WHERE t.JCCo = @TargetJCCo AND t.Notes = @MarkerPrefix + i.GroupCode
          AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'T' AND u.KeyID = t.KeyID)
    ) AS a;

    INSERT #JFFTIssue (Issue, GroupCode, Contract, CustomerPO)
    SELECT checks.Issue, t.GroupCode, t.Contract, t.CustomerPO
    FROM #JFFTWork AS t
    LEFT JOIN dbo.bJCCM AS cm ON cm.JCCo = @TargetJCCo AND cm.Contract = t.Contract
    LEFT JOIN dbo.bJBTM AS tm ON tm.JBCo = cm.JCCo AND tm.Template = cm.JBTemplate
    LEFT JOIN dbo.bJCJM AS j ON j.JCCo = @TargetJCCo AND j.Contract = t.Contract AND j.Job = t.TicketJob
    LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = @TargetJCCo AND p.Contract = t.Contract AND p.CustomerPO = t.CustomerPO
        AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'P' AND u.KeyID = p.KeyID)
    LEFT JOIN #JFFTPO AS proposedPO ON proposedPO.Contract = t.Contract AND proposedPO.CustomerPO = t.CustomerPO
    CROSS APPLY (VALUES
        (CASE WHEN cm.KeyID IS NULL THEN 'Destination contract missing' END),
        (CASE WHEN t.Bucket = 'U' AND (NOT EXISTS (
                           SELECT 1 FROM dbo.bJCCO AS flags
                           WHERE flags.JCCo = @TargetJCCo
                             AND (cm.ContractStatus = '1'
                                  OR (cm.ContractStatus = '2' AND flags.PostSoftClosedJobs = 'Y')
                                  OR (cm.ContractStatus = '3' AND (flags.PostClosedJobs = 'Y' OR @TargetJCCo = 230)))
                       ) 
                       OR ISNULL(cm.DefaultBillType,'') NOT IN ('T','B') OR tm.KeyID IS NULL)
               THEN 'Unbilled ticket needs a T&M contract and template eligible for Field Ticket load' END),
        (CASE WHEN t.TicketJob IS NOT NULL AND j.KeyID IS NULL THEN 'Ticket job does not belong to destination contract' END),
        (CASE WHEN t.CustomerPO IS NOT NULL AND p.KeyID IS NULL AND proposedPO.CustomerPO IS NULL
               THEN 'Customer PO missing from contract and approved PO input' END),
        (CASE WHEN t.Bucket = 'U' AND p.InactiveYN = 'Y' THEN 'Customer PO is inactive' END),
        (CASE WHEN t.CustomerPO IS NOT NULL AND NULLIF(LTRIM(RTRIM(t.CustomerPO)),'') IS NULL
               THEN 'Use NULL for an approved ticket with no customer PO' END),
        (CASE WHEN t.CustomerPO IS NULL AND t.AllowPOOverride = 0 THEN 'Blank customer PO needs an approved decision' END),
        (CASE WHEN t.MatchCount > 1 THEN 'Migration group matches multiple tickets' END),
        (CASE WHEN @FinalizeHistorical = 0 AND t.Bucket = 'B' AND t.MatchCount = 0
               THEN 'Historical ticket finalization needs approval' END),
        (CASE WHEN t.MatchCount = 1 AND
                   (t.TicketContract <> t.Contract OR ISNULL(t.TicketPO,'') <> ISNULL(t.CustomerPO,'')
                    OR ISNULL(t.ExistingTicketJob,'') <> ISNULL(t.TicketJob,'')
                    OR (t.Bucket = 'B' AND (ISNULL(t.Status,'') <> 'B'
                         OR t.ExistingBillMonth IS NULL OR t.ExistingBillMonth <> t.BillMonth
                         OR t.ExistingBillNumber IS NULL OR t.ExistingBillNumber <> t.BillNumber))
                    OR (t.Bucket = 'U' AND (ISNULL(t.Status,'') NOT IN ('O','A')
                         OR t.ExistingBillMonth IS NOT NULL OR t.ExistingBillNumber IS NOT NULL)))
               THEN 'Existing migration ticket differs from approved input' END),
        (CASE WHEN t.ExpectedCostRows <> (SELECT COUNT_BIG(*) FROM #JFFTCost AS c WHERE c.GroupCode = t.GroupCode)
               THEN 'Supplied cost keys do not match the approved group count' END),
        (CASE WHEN t.MatchCount = 1 AND EXISTS (
                  SELECT 1 FROM dbo.bJCCD AS c WHERE c.JCFTKeyID = t.TicketKeyID
                    AND NOT EXISTS (SELECT 1 FROM #JFFTCost AS input
                                    WHERE input.GroupCode = t.GroupCode AND input.TargetCostKeyID = c.KeyID))
               THEN 'Existing ticket includes costs outside the supplied group' END)
    ) AS checks(Issue)
    WHERE checks.Issue IS NOT NULL;

    INSERT #JFFTIssue (Issue, Contract, CustomerPO)
    SELECT checks.Issue, i.Contract, i.CustomerPO
    FROM #JFFTPO AS i
    LEFT JOIN dbo.bJCCM AS cm ON cm.JCCo = @TargetJCCo AND cm.Contract = i.Contract
    LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = @TargetJCCo AND p.Contract = i.Contract AND p.CustomerPO = i.CustomerPO
        AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'P' AND u.KeyID = p.KeyID)
    CROSS APPLY (VALUES
        (CASE WHEN cm.KeyID IS NULL THEN 'PO destination contract missing' END),
        (CASE WHEN NOT EXISTS (
                   SELECT 1 FROM dbo.budCrossRefJCContract AS x
                   WHERE x.FT = 'Y' AND x.NewJCCo = @TargetJCCo AND x.NewContract = i.Contract
               ) THEN 'PO is outside the flagged destination contracts' END),
        (CASE WHEN NULLIF(LTRIM(RTRIM(i.CustomerPO)),'') IS NULL THEN 'Approved PO input is blank' END),
        (CASE WHEN p.KeyID IS NOT NULL AND (p.SeparateInvoiceYN <> i.SeparateInvoiceYN
                   OR p.InactiveYN <> 'N' OR p.LimitAmt <> i.LimitAmt
                   OR (p.LimitAmt IS NULL AND i.LimitAmt IS NOT NULL)
                   OR (p.LimitAmt IS NOT NULL AND i.LimitAmt IS NULL))
               THEN 'Existing PO settings differ from approved PO input' END)
    ) AS checks(Issue)
    WHERE checks.Issue IS NOT NULL;

    INSERT #JFFTIssue (Issue, GroupCode, Contract, CustomerPO)
    SELECT DISTINCT 'Resolve the submitted customer PO exception first', t.GroupCode, t.Contract, t.CustomerPO
    FROM #JFFTWork AS t
    JOIN #JFFTIssue AS p ON p.Contract = t.Contract AND p.CustomerPO = t.CustomerPO
    WHERE p.GroupCode IS NULL AND p.LegacyCostKeyID IS NULL;

    ;WITH ConflictingSource AS (
        SELECT LegacyCostKeyID FROM #JFFTCost GROUP BY LegacyCostKeyID HAVING COUNT_BIG(*) > 1
    ), ConflictingTarget AS (
        SELECT TargetCostKeyID FROM #JFFTCost GROUP BY TargetCostKeyID HAVING COUNT_BIG(*) > 1
    )
    INSERT #JFFTIssue (Issue, GroupCode, LegacyCostKeyID, TargetCostKeyID, Contract, CustomerPO)
    SELECT 'Cost key is claimed by more than one mapping', c.GroupCode,
           c.LegacyCostKeyID, c.TargetCostKeyID, t.Contract, t.CustomerPO
    FROM #JFFTCost AS c
    LEFT JOIN #JFFTWork AS t ON t.GroupCode = c.GroupCode
    WHERE EXISTS (SELECT 1 FROM ConflictingSource AS s WHERE s.LegacyCostKeyID = c.LegacyCostKeyID)
       OR EXISTS (SELECT 1 FROM ConflictingTarget AS d WHERE d.TargetCostKeyID = c.TargetCostKeyID);

    /* Verify source billing detail and the converted reference to an AR-interfaced bill header. */
    SELECT input.LegacyCostKeyID, input.TargetCostKeyID, input.GroupCode, t.Contract, t.Bucket,
           t.TicketKeyID, effective.TicketKeyID AS PriorTicketKeyID, dst.JBBillStatus AS PriorBillStatus,
           dst.JBBillMonth AS PriorBillMonth, dst.JBBillNumber AS PriorBillNumber,
           src.JBBillStatus AS SourceBillStatus, src.JBBillMonth AS SourceBillMonth,
           src.JBBillNumber AS SourceBillNumber, dst.ActualCost, dst.ActualHours, dst.ActualUnits,
           CASE WHEN t.GroupCode IS NULL THEN 'Approved ticket group missing'
                WHEN src.KeyID IS NULL OR sc.KeyID IS NULL THEN 'Legacy cost, job, or contract missing'
                WHEN dst.KeyID IS NULL OR dj.KeyID IS NULL THEN 'Destination cost or job missing'
                WHEN dst.JCCo <> @TargetJCCo OR dj.Contract <> t.Contract
                  OR (t.TicketJob IS NOT NULL AND dst.Job <> t.TicketJob) THEN 'Destination cost is on the wrong company, contract, or job'
                WHEN NOT EXISTS (
                    SELECT 1 FROM dbo.budCrossRefJCContract AS x
                    WHERE x.FT = 'Y' AND x.OldJCCo = src.JCCo AND x.OldContract = sc.Contract COLLATE DATABASE_DEFAULT
                      AND x.NewJCCo = @TargetJCCo AND x.NewContract = t.Contract
                ) THEN 'Legacy contract has no matching FT=Y destination'
                WHEN t.AllowPOOverride = 0
                  AND ISNULL(NULLIF(LTRIM(RTRIM(sc.udOwnerPO)),''),'') COLLATE DATABASE_DEFAULT <> ISNULL(t.CustomerPO,'')
                    THEN 'Legacy PO differs from ticket PO'
                WHEN NOT EXISTS (
                    SELECT src.ActualCost, src.ActualHours, src.ActualUnits
                    INTERSECT SELECT dst.ActualCost, dst.ActualHours, dst.ActualUnits
                )
                    THEN 'Legacy and destination cost, hours, or units differ'
                WHEN ISNULL(mappedCostType.MappingCount,0) > 1
                    THEN 'Cost type cross-reference has competing destination types'
                WHEN dst.CostType <> COALESCE(mappedCostType.ConvertedCostType,src.CostType)
                    THEN 'Destination cost type does not match the cost type cross-reference'
                WHEN effective.TicketKeyID IS NOT NULL AND (t.TicketKeyID IS NULL OR effective.TicketKeyID <> t.TicketKeyID)
                    THEN 'Destination cost is already on another ticket'
                WHEN t.MatchCount = 1 AND effective.TicketKeyID IS NULL
                    THEN 'Existing ticket is missing an approved cost link'
                WHEN t.Bucket = 'B' AND
                    (ISNULL(src.JBBillStatus,'') <> '1' OR sb.ARTrans IS NULL
                     OR sourceBridge.BridgeRows <> 1 OR sourceBridge.LineMatches <> 1
                     OR ISNULL(dst.JBBillStatus,'') <> '1' OR db.ARTrans IS NULL
                     OR dst.JBBillMonth <> t.BillMonth OR dst.JBBillNumber <> t.BillNumber)
                    THEN 'Historical cost lacks a confirmed source or destination AR bill link'
                WHEN t.Bucket = 'U' AND
                    (ISNULL(src.JBBillStatus,'0') <> '0' OR src.JBBillMonth IS NOT NULL OR ISNULL(src.JBBillNumber,0) <> 0
                     OR sourceBridge.BridgeRows <> 0
                     OR ISNULL(dst.JBBillStatus,'0') <> '0' OR dst.JBBillMonth IS NOT NULL OR ISNULL(dst.JBBillNumber,0) <> 0
                     OR EXISTS (
                         SELECT 1 FROM dbo.bJBIJ AS b
                         WHERE b.JBCo = dst.JCCo AND b.JCMonth = dst.Mth AND b.JCTrans = dst.CostTrans
                     ))
                    THEN 'Unbilled cost has billing activity or a conflicting status'
                WHEN t.Bucket = 'U' AND
                    (src.Source IS NULL OR dst.Source IS NULL OR stm.KeyID IS NULL OR dtm.KeyID IS NULL
                     OR src.Source NOT IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse','MS Tickets','IN MatlOrd',
                                         'AR Receipt','SM WorkOrd',CASE stm.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' ELSE '' END)
                     OR dst.Source NOT IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse','MS Tickets','IN MatlOrd',
                                         'AR Receipt','SM WorkOrd',CASE dtm.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' ELSE '' END)
                     OR NOT EXISTS (
                         SELECT 1 FROM dbo.bJCJP AS p
                         JOIN dbo.bJCCI AS i ON i.JCCo = p.JCCo AND i.Contract = p.Contract AND i.Item = p.Item
                         WHERE p.JCCo = dst.JCCo AND p.Job = dst.Job AND p.PhaseGroup = dst.PhaseGroup
                           AND p.Phase = dst.Phase AND p.Contract = t.Contract AND i.BillType IN ('T','B')
                     ))
                    THEN 'Cost source or destination phase is outside T&M ticket selection'
           END AS CostIssue,
           sj.JCCo AS LegacyJCCo, sj.Job COLLATE DATABASE_DEFAULT AS LegacyJob
    INTO #JFFTCheck
    FROM #JFFTCost AS input
    LEFT JOIN #JFFTWork AS t ON t.GroupCode = input.GroupCode
    LEFT JOIN CV_Viewpoint_Source.dbo.bJCCD AS src ON src.KeyID = input.LegacyCostKeyID
    LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS sj ON sj.JCCo = src.JCCo AND sj.Job = src.Job
    LEFT JOIN CV_Viewpoint_Source.dbo.bJCCM AS sc ON sc.JCCo = sj.JCCo AND sc.Contract = sj.Contract
    LEFT JOIN CV_Viewpoint_Source.dbo.bJBTM AS stm ON stm.JBCo = sc.JCCo AND stm.Template = sc.JBTemplate
    LEFT JOIN CV_Viewpoint_Source.dbo.bJBIN AS sb ON sb.JBCo = src.JCCo AND sb.BillMonth = src.JBBillMonth
        AND sb.BillNumber = src.JBBillNumber AND sb.Contract = sc.Contract AND sb.BillType IN ('T','B')
    LEFT JOIN dbo.bJCCD AS dst ON dst.KeyID = input.TargetCostKeyID
    CROSS APPLY (VALUES (CASE WHEN EXISTS (
        SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'C' AND u.KeyID = dst.KeyID
            AND u.TicketKeyID = dst.JCFTKeyID
    ) THEN NULL ELSE dst.JCFTKeyID END)) AS effective (TicketKeyID)
    LEFT JOIN #JFFTCostTypeMap AS mappedCostType ON mappedCostType.LegacyPhaseGroup = src.PhaseGroup
        AND mappedCostType.LegacyCostType = src.CostType AND mappedCostType.ConvertedPhaseGroup = dst.PhaseGroup
    LEFT JOIN dbo.bJCJM AS dj ON dj.JCCo = dst.JCCo AND dj.Job = dst.Job
    LEFT JOIN dbo.bJCCM AS dc ON dc.JCCo = dj.JCCo AND dc.Contract = dj.Contract
    LEFT JOIN dbo.bJBTM AS dtm ON dtm.JBCo = dc.JCCo AND dtm.Template = dc.JBTemplate
    LEFT JOIN dbo.bJBIN AS db ON db.JBCo = dst.JCCo AND db.BillMonth = dst.JBBillMonth
        AND db.BillNumber = dst.JBBillNumber AND db.Contract = dj.Contract AND db.BillType IN ('T','B')
    OUTER APPLY (
        SELECT COUNT_BIG(*) AS BridgeRows, COUNT_BIG(d.KeyID) AS LineMatches
        FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
        LEFT JOIN CV_Viewpoint_Source.dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth
            AND d.BillNumber = b.BillNumber AND d.Line = b.Line AND d.Seq = b.Seq AND b.BillStatus = 1
            AND b.BillMonth = sb.BillMonth AND b.BillNumber = sb.BillNumber
        WHERE b.JBCo = src.JCCo AND b.JCMonth = src.Mth AND b.JCTrans = src.CostTrans
    ) AS sourceBridge;

    INSERT #JFFTIssue (Issue, GroupCode, LegacyCostKeyID, TargetCostKeyID, Contract, CustomerPO)
    SELECT c.CostIssue, c.GroupCode, c.LegacyCostKeyID, c.TargetCostKeyID, c.Contract, t.CustomerPO
    FROM #JFFTCheck AS c
    LEFT JOIN #JFFTWork AS t ON t.GroupCode = c.GroupCode
    WHERE c.CostIssue IS NOT NULL;

    SELECT i.Contract, i.CustomerPO,
           CASE WHEN EXISTS (
                    SELECT 1 FROM #JFFTIssue AS ex WHERE ex.GroupCode IS NULL AND ex.LegacyCostKeyID IS NULL
                        AND ex.Contract = i.Contract AND ex.CustomerPO = i.CustomerPO
                ) THEN 'HELD' WHEN p.KeyID IS NOT NULL THEN 'ALREADY PRESENT'
                  ELSE 'READY' END AS Selection
    INTO #JFFTPOSelection
    FROM #JFFTPO AS i
    LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = @TargetJCCo AND p.Contract = i.Contract AND p.CustomerPO = i.CustomerPO
        AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'P' AND u.KeyID = p.KeyID);

    SELECT t.GroupCode,
           CASE WHEN EXISTS (SELECT 1 FROM #JFFTIssue AS ex WHERE ex.GroupCode = t.GroupCode)
                    THEN 'HELD' WHEN t.TicketKeyID IS NOT NULL THEN 'ALREADY PRESENT'
                    ELSE 'READY' END AS Selection
    INTO #JFFTTicketSelection
    FROM #JFFTWork AS t;

    SELECT '01 Load summary' AS ResultSet, @Apply AS ApplyMode, @TargetJCCo AS DestinationCompany,
           (SELECT COUNT_BIG(*) FROM #JFFTIssue) AS BlockingIssues,
           (SELECT COUNT_BIG(*) FROM #JFFTPOSelection WHERE Selection = 'READY') AS ReadyPOs,
           (SELECT COUNT_BIG(*) FROM #JFFTPOSelection WHERE Selection = 'HELD') AS HeldPOs,
           (SELECT COUNT_BIG(*) FROM #JFFTTicketSelection WHERE Selection = 'READY') AS ReadyTickets,
           (SELECT COUNT_BIG(*) FROM #JFFTTicketSelection WHERE Selection = 'HELD') AS HeldTickets,
           (SELECT COUNT_BIG(*) FROM #JFFTTicketSelection WHERE Selection = 'ALREADY PRESENT') AS ExistingTickets,
           (SELECT COUNT_BIG(*) FROM #JFFTCheck AS c JOIN #JFFTTicketSelection AS t
                        ON t.GroupCode = c.GroupCode AND t.Selection = 'READY') AS ReadyCostRows,
           @FinalizeHistorical AS HistoricalFinalizationEnabled;

    SELECT '02 Held exceptions' AS ResultSet, *
    FROM #JFFTIssue ORDER BY Issue, GroupCode, Contract, CustomerPO, LegacyCostKeyID;

    SELECT '03 Ticket groups' AS ResultSet, picked.Selection, t.GroupCode, t.Contract, t.TicketJob, t.CustomerPO,
           t.Bucket, t.BillMonth, t.BillNumber, t.FieldTicket AS ExistingFieldTicket,
           COALESCE(po.SeparateInvoiceYN, proposedPO.SeparateInvoiceYN) AS SeparateInvoiceYN,
           t.ExpectedCostRows, COUNT_BIG(c.LegacyCostKeyID) AS SuppliedCostRows
    FROM #JFFTWork AS t
    JOIN #JFFTTicketSelection AS picked ON picked.GroupCode = t.GroupCode
    LEFT JOIN #JFFTCheck AS c ON c.GroupCode = t.GroupCode
    LEFT JOIN dbo.vJCCMPO AS po ON po.JCCo = @TargetJCCo AND po.Contract = t.Contract AND po.CustomerPO = t.CustomerPO
        AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'P' AND u.KeyID = po.KeyID)
    LEFT JOIN #JFFTPO AS proposedPO ON proposedPO.Contract = t.Contract AND proposedPO.CustomerPO = t.CustomerPO
    GROUP BY picked.Selection, t.GroupCode, t.Contract, t.TicketJob, t.CustomerPO, t.Bucket, t.BillMonth, t.BillNumber,
             t.ExpectedCostRows,
             t.FieldTicket, COALESCE(po.SeparateInvoiceYN, proposedPO.SeparateInvoiceYN)
    ORDER BY picked.Selection, t.Contract, t.Bucket, t.GroupCode;

    SELECT 'PO selection' AS ResultSet, picked.Selection, picked.Contract, picked.CustomerPO,
           input.LimitAmt, input.SeparateInvoiceYN
    FROM #JFFTPOSelection AS picked
    JOIN #JFFTPO AS input ON input.Contract = picked.Contract AND input.CustomerPO = picked.CustomerPO
    ORDER BY picked.Selection, picked.Contract, picked.CustomerPO;


    /* Resolve Owner Job No from the legacy job represented by the approved cost keys. */
    ;WITH LegacyTicketJobs AS (
        SELECT DISTINCT GroupCode, LegacyJCCo, LegacyJob
        FROM #JFFTCheck
        WHERE GroupCode IS NOT NULL
    ), TicketJobSource AS (
        SELECT GroupCode, COUNT_BIG(LegacyJCCo) AS LegacyJobCount,
               COUNT_BIG(*) - COUNT_BIG(LegacyJCCo) AS UnresolvedJobs,
               MIN(LegacyJCCo) AS LegacyJCCo, MIN(LegacyJob) AS LegacyJob
        FROM LegacyTicketJobs
        GROUP BY GroupCode
    )
    SELECT t.GroupCode, job.JCCo AS LegacyJCCo, RTRIM(job.Job) COLLATE DATABASE_DEFAULT AS LegacyJob,
           RTRIM(job.Contract) COLLATE DATABASE_DEFAULT AS LegacyContract,
           source.LegacyCustomerReference, source.LegacyJobDescription,
           parsed.WorkOrders AS WorkOrdersInDescription,
           choice.SourceField AS ProposedSource,
           CONVERT(varchar(30), CASE WHEN assessment.BlankReason IS NULL THEN choice.OwnerJobNo END)
               AS ProposedOwnerJobNo,
           COALESCE(assessment.BlankReason, 'Value resolved') AS OwnerJobNoDisposition
    INTO #JFFTOwnerJobNo
    FROM #JFFTWork AS t
    LEFT JOIN TicketJobSource AS mapped ON mapped.GroupCode = t.GroupCode
    LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS job WITH (HOLDLOCK)
        ON mapped.LegacyJobCount = 1 AND mapped.UnresolvedJobs = 0
        AND job.JCCo = mapped.LegacyJCCo AND job.Job = mapped.LegacyJob COLLATE DATABASE_DEFAULT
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
            WHEN mapped.UnresolvedJobs > 0 THEN 'Legacy cost job not resolved'
            WHEN mapped.LegacyJobCount > 1 THEN 'Multiple legacy jobs in ticket group'
            WHEN job.KeyID IS NULL THEN 'Legacy job not resolved'
            WHEN legacyContract.KeyID IS NULL THEN 'Legacy contract not resolved'
            WHEN source.LegacyCustomerReference IS NULL AND routing.PointsToAnotherJob = 1
                THEN 'Description points to another legacy job'
            WHEN source.LegacyCustomerReference IS NULL AND parsed.WorkOrderCount > 1
                THEN 'Multiple work orders in legacy job description'
            WHEN choice.OwnerJobNo IS NULL THEN 'No recognized work order in legacy job description'
            WHEN DATALENGTH(choice.OwnerJobNo) > 30 THEN 'Value exceeds 30 bytes'
        END)
    ) AS assessment (BlankReason);

    CREATE UNIQUE CLUSTERED INDEX IX_JFFTOwnerJobNo_GroupCode ON #JFFTOwnerJobNo (GroupCode);

    SELECT 'Owner Job No preview' AS ResultSet, @TargetJCCo AS JCCo, t.GroupCode, t.Contract,
           t.FieldTicket AS ExistingFieldTicket, t.TicketJob, t.CustomerPO,
           ownerJob.LegacyJCCo, ownerJob.LegacyJob, ownerJob.LegacyContract,
           ownerJob.LegacyCustomerReference, ownerJob.LegacyJobDescription, ownerJob.WorkOrdersInDescription,
           f.OwnerJobNo AS ExistingOwnerJobNo, ownerJob.ProposedOwnerJobNo,
           ownerJob.ProposedSource, ownerJob.OwnerJobNoDisposition
    FROM #JFFTWork AS t
    JOIN #JFFTOwnerJobNo AS ownerJob ON ownerJob.GroupCode = t.GroupCode
    LEFT JOIN dbo.vJCFT AS f ON f.KeyID = t.TicketKeyID AND f.JCCo = @TargetJCCo
    ORDER BY t.Contract, t.GroupCode;


    DECLARE @PlanTickets bigint = (SELECT COUNT_BIG(*) FROM #JFFTTicketSelection WHERE Selection = 'READY');
    DECLARE @PlanCosts bigint = (SELECT COUNT_BIG(*) FROM #JFFTCheck);
    DECLARE @MissingHistoricalGroups bigint = (
        SELECT COUNT_BIG(*) FROM #HistoryCoverage WHERE SourceCount <> MappedWithReference
    );
    DECLARE @HiddenCosts bigint = (
        SELECT COUNT_BIG(*) FROM #JFFTCost AS mapped
        LEFT JOIN dbo.JCCD AS cost ON cost.KeyID = mapped.TargetCostKeyID AND cost.JCCo = @TargetJCCo
        LEFT JOIN dbo.JCJM AS job ON job.JCCo = cost.JCCo AND job.Job = cost.Job
        WHERE cost.KeyID IS NULL OR job.KeyID IS NULL
    );
    DECLARE @PlanHash varbinary(32) = HASHBYTES('SHA2_256', (
        SELECT @TargetJCCo AS JCCo, @PriorRunID AS PriorRunID,
               HASHBYTES('SHA2_256', (SELECT * FROM #JFUndo
                   ORDER BY EntryType, KeyID FOR JSON PATH, INCLUDE_NULL_VALUES)) AS PriorJournalHash,
               HASHBYTES('SHA2_256', (SELECT t.GroupCode, t.Contract, t.TicketJob, t.CustomerPO, t.Description,
                       t.Bucket, t.BillMonth, t.BillNumber, t.ExpectedCostRows, ownerJob.ProposedOwnerJobNo
                   FROM #JFFTWork AS t JOIN #JFFTOwnerJobNo AS ownerJob ON ownerJob.GroupCode = t.GroupCode
                   ORDER BY t.GroupCode FOR JSON PATH, INCLUDE_NULL_VALUES)) AS TicketHash,
               HASHBYTES('SHA2_256', (SELECT GroupCode, LegacyCostKeyID, TargetCostKeyID, PriorBillStatus,
                       PriorBillMonth, PriorBillNumber, ActualCost, ActualHours, ActualUnits
                   FROM #JFFTCheck ORDER BY GroupCode, LegacyCostKeyID, TargetCostKeyID
                   FOR JSON PATH, INCLUDE_NULL_VALUES)) AS CostHash,
               HASHBYTES('SHA2_256', (SELECT * FROM #JFFTPO ORDER BY Contract, CustomerPO
                   FOR JSON PATH, INCLUDE_NULL_VALUES)) AS POHash,
               HASHBYTES('SHA2_256', (SELECT * FROM #JFRefreshMissingContracts ORDER BY OldJCCo, OldContract, NewContract
                   FOR JSON PATH, INCLUDE_NULL_VALUES)) AS AbsentSourceHash
        FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER
    ));
    DECLARE @CanApply bit = CASE
        WHEN @PlanTickets > 0 AND @PlanCosts > 0 AND @MissingHistoricalGroups = 0 AND @HiddenCosts = 0
         AND NOT EXISTS (SELECT 1 FROM #JFFTIssue)
         AND NOT EXISTS (SELECT 1 FROM #JFFTTicketSelection WHERE Selection <> 'READY')
         AND NOT EXISTS (SELECT 1 FROM #JFFTPOSelection WHERE Selection <> 'READY')
        THEN 1 ELSE 0 END;

    SELECT 'Cutover refresh plan' AS ResultSet, @TargetJCCo AS JCCo, @PriorRunID AS ReplacingRunID,
           (SELECT COUNT_BIG(*) FROM #JFUndo WHERE EntryType = 'T') AS PriorTickets,
           @PlanTickets AS NewTickets, @PlanCosts AS NewCostLinks,
           (SELECT COUNT_BIG(*) FROM #JFFTPOSelection WHERE Selection = 'READY') AS NewPOs,
           (SELECT COUNT_BIG(*) FROM #JFFTWork WHERE CustomerPO IS NULL) AS BlankCustomerPOs,
           (SELECT COUNT_BIG(*) FROM #JFFTOwnerJobNo WHERE ProposedOwnerJobNo IS NULL) AS BlankOwnerJobNos,
           (SELECT COUNT_BIG(*) FROM #JFRefreshMissingContracts) AS FlaggedLegacyContractsAbsent,
           @MissingHistoricalGroups AS IncompleteHistoricalGroups, @HiddenCosts AS CostsNotVisibleToVista,
           @CanApply AS CanApply, CONVERT(varchar(66), @PlanHash, 1) AS PlanHash;

    IF @Apply = 0 RETURN;
    IF @CanApply = 0 THROW 51412, 'The final refresh has unresolved load blockers.', 1;
    IF @ApprovedPlanHash <> @PlanHash OR @PlanHash IS NULL
        THROW 51413, 'The current refresh plan differs from the approved preview.', 1;

    IF @PriorRunID IS NOT NULL
    BEGIN
        /* Vista's delete trigger and assignment procedure require an open ticket. */
        UPDATE f SET Status = 'O', JBBillMonth = NULL, JBBillNumber = NULL
        FROM dbo.vJCFT AS f JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID
        WHERE f.Status = 'B';

        DECLARE @UndoKeys dbo.tvpBigIntValues;
        INSERT @UndoKeys (ID) SELECT KeyID FROM #JFUndo WHERE EntryType = 'C';
        IF EXISTS (SELECT 1 FROM @UndoKeys)
        BEGIN
            DECLARE @UndoReturnCode int, @UndoMessage varchar(255), @UndoError nvarchar(320);
            EXEC @UndoReturnCode = dbo.vspJCCDChangeFieldTicket @JCCo = @UndoJCCo, @JCFTKeyID = NULL,
                @KeyIDs = @UndoKeys, @ClearFieldTicket = 'Y', @msg = @UndoMessage OUTPUT;
            IF @UndoReturnCode <> 0
            BEGIN
                SET @UndoError = CONCAT('Vista could not clear the cost ticket links. ', @UndoMessage);
                THROW 51104, @UndoError, 1;
            END;
        END;

        IF EXISTS (
            SELECT 1 FROM #JFUndo AS u LEFT JOIN dbo.bJCCD AS c ON c.KeyID = u.KeyID
            WHERE u.EntryType = 'C' AND (c.KeyID IS NULL OR c.JCFTKeyID IS NOT NULL
               OR u.CostBeforeHash <> HASHBYTES('SHA2_256',(
                    SELECT c.JBBillStatus, c.JBBillMonth, c.JBBillNumber, c.ActualCost, c.ActualHours, c.ActualUnits
                    FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)))
        ) THROW 51105, 'Cost links or billing amounts did not reconcile after undo.', 1;

        DELETE f FROM dbo.vJCFT AS f JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID;
        DELETE p FROM dbo.vJCCMPO AS p JOIN #JFUndo AS u ON u.EntryType = 'P' AND u.KeyID = p.KeyID;
        IF @RestoreCounter = 1
            UPDATE dbo.bJCCO SET NextFieldTicket = @PriorNext WHERE JCCo = @UndoJCCo;

        IF EXISTS (SELECT 1 FROM dbo.vJCFT AS f JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID)
           OR EXISTS (SELECT 1 FROM dbo.vJCCMPO AS p JOIN #JFUndo AS u ON u.EntryType = 'P' AND u.KeyID = p.KeyID)
           OR (@RestoreCounter = 1 AND NOT EXISTS (
                SELECT NextFieldTicket FROM dbo.bJCCO WHERE JCCo = @UndoJCCo INTERSECT SELECT @PriorNext))
           THROW 51106, 'The tickets, POs, or numbering setting did not reconcile.', 1;

        UPDATE dbo.JFFieldTicketLoadJournal
        SET RolledBackAt = SYSUTCDATETIME(), RolledBackBy = ORIGINAL_LOGIN()
        WHERE RunID = @PriorRunID AND EntryType = 'R' AND KeyID = 0;
    END;
    SELECT @NextTicketBefore = NextFieldTicket FROM dbo.bJCCO WHERE JCCo = @TargetJCCo;

    IF OBJECT_ID(N'dbo.JFFieldTicketLoadJournal', 'U') IS NULL
        EXEC sys.sp_executesql N'
            CREATE TABLE dbo.JFFieldTicketLoadJournal (
                RunID uniqueidentifier NOT NULL,
                EntryType char(1) NOT NULL CHECK (EntryType IN (''R'',''P'',''T'',''C'')),
                KeyID bigint NOT NULL,
                JCCo tinyint NOT NULL,
                TicketKeyID bigint NULL,
                TicketNumber int NULL,
                PriorTicketKeyID bigint NULL,
                PriorNextNumber int NULL,
                AfterNextNumber int NULL,
                AfterMaxTicketKeyID bigint NULL,
                PostHash varbinary(32) NULL,
                CostBeforeHash varbinary(32) NULL,
                BillReferenceHash varbinary(32) NULL,
                ExpectedPOs bigint NULL,
                ExpectedTickets bigint NULL,
                ExpectedCosts bigint NULL,
                RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
                RecordedBy sysname NULL,
                RolledBackAt datetime2(3) NULL,
                RolledBackBy sysname NULL,
                CONSTRAINT PK_JFFieldTicketLoadJournal PRIMARY KEY (RunID, EntryType, KeyID)
            );';

    DECLARE @InsertedPOs TABLE (KeyID bigint NOT NULL PRIMARY KEY);
    INSERT dbo.vJCCMPO (JCCo, Contract, CustomerPO, Description, LimitAmt, SeparateInvoiceYN, InactiveYN)
    OUTPUT inserted.KeyID INTO @InsertedPOs
    SELECT @TargetJCCo, i.Contract, i.CustomerPO, i.Description, i.LimitAmt, i.SeparateInvoiceYN, 'N'
    FROM #JFFTPO AS i
    JOIN #JFFTPOSelection AS picked ON picked.Contract = i.Contract AND picked.CustomerPO = i.CustomerPO
        AND picked.Selection = 'READY'
    WHERE NOT EXISTS (SELECT 1 FROM dbo.vJCCMPO AS p WITH (UPDLOCK,HOLDLOCK)
                      WHERE p.JCCo = @TargetJCCo AND p.Contract = i.Contract AND p.CustomerPO = i.CustomerPO);

    DECLARE @GroupCode varchar(80), @FieldTicket int, @KeyID bigint,
            @ReturnCode int, @Message varchar(255), @Error nvarchar(400);
    DECLARE @Keys dbo.tvpBigIntValues;
    DECLARE @Created TABLE (KeyID bigint NOT NULL);

    DECLARE ticketCursor CURSOR LOCAL FAST_FORWARD FOR
        SELECT GroupCode FROM #JFFTTicketSelection WHERE Selection = 'READY' ORDER BY GroupCode;
    OPEN ticketCursor;
    FETCH NEXT FROM ticketCursor INTO @GroupCode;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @Message = NULL;
        EXEC @ReturnCode = dbo.vspJCFieldTicketGetNextNumber @JCCo = @TargetJCCo,
             @NextFieldTicket = @FieldTicket OUTPUT, @msg = @Message OUTPUT;
        IF @ReturnCode <> 0 OR ISNULL(@FieldTicket,0) < 1
        BEGIN
            SET @Error = CONCAT('Vista ticket numbering failed for ', @GroupCode, '. ', @Message);
            THROW 51006, @Error, 1;
        END;

        DELETE FROM @Created;
        INSERT dbo.vJCFT (JCCo, FieldTicket, Contract, DateCreated, CreatedBy, Description,
                          CustomerPO, Status, Notes, TicketJob, OwnerJobNo)
        OUTPUT inserted.KeyID INTO @Created
        SELECT @TargetJCCo, @FieldTicket, t.Contract, GETDATE(), LEFT(ORIGINAL_LOGIN(),120),
               t.Description, t.CustomerPO, 'O', @MarkerPrefix + t.GroupCode, t.TicketJob,
               ownerJob.ProposedOwnerJobNo
        FROM #JFFTWork AS t
        JOIN #JFFTOwnerJobNo AS ownerJob ON ownerJob.GroupCode = t.GroupCode
        WHERE t.GroupCode = @GroupCode;
        SELECT @KeyID = KeyID FROM @Created;
        IF (SELECT COUNT_BIG(*) FROM @Created) <> 1
            THROW 51011, 'Ticket insert did not return exactly one Vista ticket key.', 1;

        DELETE FROM @Keys;
        INSERT @Keys (ID) SELECT TargetCostKeyID FROM #JFFTCost WHERE GroupCode = @GroupCode;
        SET @Message = NULL;
        EXEC @ReturnCode = dbo.vspJCCDChangeFieldTicket @JCCo = @TargetJCCo, @JCFTKeyID = @KeyID,
             @KeyIDs = @Keys, @ClearFieldTicket = 'N', @msg = @Message OUTPUT;
        IF @ReturnCode <> 0 OR EXISTS (
            SELECT 1 FROM @Keys AS k LEFT JOIN dbo.bJCCD AS c ON c.KeyID = k.ID
            WHERE c.JCFTKeyID IS NULL OR c.JCFTKeyID <> @KeyID
        )
        BEGIN
            SET @Error = CONCAT('Vista cost assignment failed for ', @GroupCode, '. ', @Message);
            THROW 51007, @Error, 1;
        END;

        /* Migration-only status for a ticket whose costs already passed the AR billing checks. */
        UPDATE f SET Status = 'B', JBBillMonth = t.BillMonth, JBBillNumber = t.BillNumber
        FROM dbo.vJCFT AS f
        JOIN #JFFTWork AS t ON t.GroupCode = @GroupCode AND t.Bucket = 'B'
        WHERE f.KeyID = @KeyID AND f.Status = 'O';

        UPDATE #JFFTWork SET TicketKeyID = @KeyID, FieldTicket = @FieldTicket WHERE GroupCode = @GroupCode;
        FETCH NEXT FROM ticketCursor INTO @GroupCode;
    END;
    CLOSE ticketCursor;
    DEALLOCATE ticketCursor;

    IF EXISTS (
        SELECT 1 FROM #JFFTCheck AS original
        JOIN #JFFTWork AS t ON t.GroupCode = original.GroupCode
        JOIN #JFFTTicketSelection AS picked ON picked.GroupCode = t.GroupCode AND picked.Selection = 'READY'
        LEFT JOIN dbo.bJCCD AS c ON c.KeyID = original.TargetCostKeyID
        WHERE c.KeyID IS NULL OR c.JCFTKeyID IS NULL OR c.JCFTKeyID <> t.TicketKeyID
           OR NOT EXISTS (
               SELECT c.JBBillStatus, c.JBBillMonth, c.JBBillNumber, c.ActualCost, c.ActualHours, c.ActualUnits
               INTERSECT
               SELECT original.PriorBillStatus, original.PriorBillMonth, original.PriorBillNumber,
                      original.ActualCost, original.ActualHours, original.ActualUnits
           )
    ) THROW 51008, 'Post-load cost assignment or billing reconciliation failed.', 1;

    IF EXISTS (
        SELECT 1 FROM #JFFTWork AS t
        JOIN #JFFTTicketSelection AS picked ON picked.GroupCode = t.GroupCode AND picked.Selection = 'READY'
        LEFT JOIN dbo.vJCFT AS f ON f.KeyID = t.TicketKeyID
        JOIN #JFFTOwnerJobNo AS ownerJob ON ownerJob.GroupCode = t.GroupCode
        WHERE f.KeyID IS NULL OR f.JCCo <> @TargetJCCo OR f.Contract <> t.Contract
           OR (t.MatchCount = 0 AND NOT EXISTS (
               SELECT CONVERT(varbinary(30), f.OwnerJobNo)
               INTERSECT
               SELECT CONVERT(varbinary(30), ownerJob.ProposedOwnerJobNo)
           ))
           OR ISNULL(f.CustomerPO,'') <> ISNULL(t.CustomerPO,'')
           OR ISNULL(f.TicketJob,'') <> ISNULL(t.TicketJob,'')
           OR (t.Bucket = 'B' AND (ISNULL(f.Status,'') <> 'B' OR f.JBBillMonth IS NULL
                  OR f.JBBillMonth <> t.BillMonth OR f.JBBillNumber IS NULL OR f.JBBillNumber <> t.BillNumber))
           OR (t.Bucket = 'U' AND (ISNULL(f.Status,'') NOT IN ('O','A')
                  OR f.JBBillMonth IS NOT NULL OR f.JBBillNumber IS NOT NULL))
    ) THROW 51009, 'Post-load ticket reconciliation failed.', 1;

    IF EXISTS (
        SELECT 1 FROM #JFFTPO AS i
        JOIN #JFFTPOSelection AS picked ON picked.Contract = i.Contract AND picked.CustomerPO = i.CustomerPO
            AND picked.Selection = 'READY'
        LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = @TargetJCCo AND p.Contract = i.Contract AND p.CustomerPO = i.CustomerPO
        WHERE p.KeyID IS NULL OR p.InactiveYN <> 'N' OR p.SeparateInvoiceYN <> i.SeparateInvoiceYN
           OR NOT EXISTS (SELECT p.LimitAmt INTERSECT SELECT i.LimitAmt)
    ) THROW 51010, 'Post-load customer PO reconciliation failed.', 1;

    INSERT dbo.JFFieldTicketLoadJournal (RunID, EntryType, KeyID, JCCo, PriorNextNumber,
                                        AfterNextNumber, AfterMaxTicketKeyID, RecordedBy,
                                        ExpectedPOs, ExpectedTickets, ExpectedCosts)
    SELECT @RunID, 'R', 0, @TargetJCCo, @NextTicketBefore, co.NextFieldTicket,
           (SELECT MAX(f.KeyID) FROM dbo.vJCFT AS f WHERE f.JCCo = @TargetJCCo), ORIGINAL_LOGIN(),
           (SELECT COUNT_BIG(*) FROM @InsertedPOs),
           (SELECT COUNT_BIG(*) FROM #JFFTTicketSelection WHERE Selection = 'READY'),
           (SELECT COUNT_BIG(*) FROM #JFFTCheck AS c JOIN #JFFTTicketSelection AS picked
                  ON picked.GroupCode = c.GroupCode AND picked.Selection = 'READY')
    FROM dbo.bJCCO AS co WHERE co.JCCo = @TargetJCCo;

    INSERT dbo.JFFieldTicketLoadJournal (RunID, EntryType, KeyID, JCCo, PostHash, BillReferenceHash)
    SELECT @RunID, 'P', p.KeyID, p.JCCo,
           HASHBYTES('SHA2_256',(SELECT p.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)),
           HASHBYTES('SHA2_256',COALESCE((SELECT b.KeyID FROM dbo.bJBIN AS b
               WHERE b.JBCo = p.JCCo AND b.Contract = p.Contract AND b.CustomerReference = p.CustomerPO
               ORDER BY b.KeyID FOR JSON PATH), N'[]'))
    FROM @InsertedPOs AS i JOIN dbo.vJCCMPO AS p ON p.KeyID = i.KeyID;

    INSERT dbo.JFFieldTicketLoadJournal (RunID, EntryType, KeyID, JCCo, TicketNumber, PostHash)
    SELECT @RunID, 'T', f.KeyID, f.JCCo, f.FieldTicket,
           HASHBYTES('SHA2_256',(SELECT f.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER))
    FROM #JFFTWork AS t
    JOIN #JFFTTicketSelection AS picked ON picked.GroupCode = t.GroupCode AND picked.Selection = 'READY'
    JOIN dbo.vJCFT AS f ON f.KeyID = t.TicketKeyID;

    INSERT dbo.JFFieldTicketLoadJournal (RunID, EntryType, KeyID, JCCo, TicketKeyID, PriorTicketKeyID,
                                        PostHash, CostBeforeHash)
    SELECT @RunID, 'C', c.KeyID, c.JCCo, t.TicketKeyID, old.PriorTicketKeyID,
           HASHBYTES('SHA2_256',(SELECT c.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)),
           HASHBYTES('SHA2_256',(SELECT old.PriorBillStatus AS JBBillStatus, old.PriorBillMonth AS JBBillMonth,
             old.PriorBillNumber AS JBBillNumber, old.ActualCost, old.ActualHours, old.ActualUnits
             FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER))
    FROM #JFFTCheck AS old
    JOIN #JFFTWork AS t ON t.GroupCode = old.GroupCode
    JOIN #JFFTTicketSelection AS picked ON picked.GroupCode = t.GroupCode AND picked.Selection = 'READY'
    JOIN dbo.bJCCD AS c ON c.KeyID = old.TargetCostKeyID;

    IF (SELECT COUNT_BIG(*) FROM dbo.JFFieldTicketLoadJournal WHERE RunID = @RunID AND EntryType = 'T')
            <> (SELECT COUNT_BIG(*) FROM #JFFTTicketSelection WHERE Selection = 'READY')
       OR (SELECT COUNT_BIG(*) FROM dbo.JFFieldTicketLoadJournal WHERE RunID = @RunID AND EntryType = 'P')
            <> (SELECT COUNT_BIG(*) FROM @InsertedPOs)
       OR (SELECT COUNT_BIG(*) FROM dbo.JFFieldTicketLoadJournal WHERE RunID = @RunID AND EntryType = 'C')
            <> (SELECT COUNT_BIG(*) FROM #JFFTCheck AS c JOIN #JFFTTicketSelection AS picked
                      ON picked.GroupCode = c.GroupCode AND picked.Selection = 'READY')
       OR NOT EXISTS (SELECT 1 FROM dbo.JFFieldTicketLoadJournal WHERE RunID = @RunID AND EntryType = 'R')
        THROW 51013, 'The undo journal is incomplete. The load will be rolled back.', 1;

    COMMIT TRANSACTION;
    SELECT 'Refresh committed' AS ResultSet, @RunID AS RunID, @PriorRunID AS ReplacedRunID,
           (SELECT COUNT_BIG(*) FROM @InsertedPOs) AS InsertedPOs,
           @PlanTickets AS InsertedTickets, @PlanCosts AS AssignedCostLinks;
    SELECT '05 Applied and reconciled ticket groups' AS ResultSet, t.GroupCode, t.TicketKeyID,
           t.FieldTicket, t.Contract, t.Bucket, f.Status, f.JBBillMonth, f.JBBillNumber
    FROM #JFFTWork AS t
    JOIN #JFFTTicketSelection AS picked ON picked.GroupCode = t.GroupCode AND picked.Selection = 'READY'
    JOIN dbo.vJCFT AS f ON f.KeyID = t.TicketKeyID
    ORDER BY t.Contract, t.GroupCode;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
