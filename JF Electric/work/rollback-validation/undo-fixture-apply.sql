SET NOCOUNT ON;
CREATE TABLE #MockJournal (
 RunID uniqueidentifier, EntryType char(1), KeyID bigint, JCCo tinyint,
 TicketKeyID bigint, TicketNumber int, PriorTicketKeyID bigint,
 PriorNextNumber int, AfterNextNumber int, AfterMaxTicketKeyID bigint,
 PostHash varbinary(32), CostBeforeHash varbinary(32), BillReferenceHash varbinary(32),
 ExpectedPOs bigint, ExpectedTickets bigint, ExpectedCosts bigint,
 RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(), RecordedBy sysname NULL,
 RolledBackAt datetime2(3) NULL, RolledBackBy sysname NULL
);
CREATE TABLE #MockCompany (JCCo tinyint, NextFieldTicket int);
CREATE TABLE #MockTicket (KeyID bigint, JCCo tinyint, FieldTicket int, Contract varchar(10),
 CustomerPO varchar(30), Status char(1), JBBillMonth smalldatetime, JBBillNumber int, Notes varchar(80));
CREATE TABLE #MockPO (KeyID bigint, JCCo tinyint, Contract varchar(10), CustomerPO varchar(30));
CREATE TABLE #MockBill (KeyID bigint, JBCo tinyint, Contract varchar(10), CustomerReference varchar(30));
CREATE TABLE #MockCost (KeyID bigint, JCCo tinyint, JCFTKeyID bigint, JBBillStatus char(1),
 JBBillMonth smalldatetime, JBBillNumber int, ActualCost decimal(16,2), ActualHours decimal(16,2), ActualUnits decimal(16,2));

DECLARE @Fixture uniqueidentifier = 'ED8D3CE3-804F-4A79-8DE6-343768292457';
INSERT #MockCompany VALUES (250,2147000001);
INSERT #MockTicket VALUES (-1001,250,2147000000,'TEST.00','PO-1','O',NULL,NULL,'new unbilled'),
 (-1002,250,2147000001,'TEST.00','PO-1','B','20260101',574,'new historical'),
 (-1020,250,57,'TEST.00','PO-KEPT','O',NULL,NULL,'pre-existing');
INSERT #MockPO VALUES (-3001,250,'TEST.00','PO-1'),(-3010,250,'TEST.00','PO-KEPT');
INSERT #MockBill VALUES (-70,250,'TEST.00','PO-1');
INSERT #MockCost VALUES (-2001,250,-1001,NULL,NULL,NULL,55,4,0),
 (-2002,250,-1002,'1','20260101',574,125,2,1),
 (-2003,250,-1020,NULL,NULL,NULL,15,20,21);
INSERT #MockJournal (RunID,EntryType,KeyID,JCCo,PriorNextNumber,AfterNextNumber,AfterMaxTicketKeyID,
                     ExpectedPOs,ExpectedTickets,ExpectedCosts)
VALUES (@Fixture,'R',0,250,2147000000,2147000001,-1001,1,2,2);
INSERT #MockJournal (RunID,EntryType,KeyID,JCCo,TicketNumber,PostHash)
SELECT @Fixture,'T',t.KeyID,t.JCCo,t.FieldTicket,
       HASHBYTES('SHA2_256',(SELECT t.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER))
FROM #MockTicket AS t WHERE t.KeyID IN (-1001,-1002);
INSERT #MockJournal (RunID,EntryType,KeyID,JCCo,PostHash,BillReferenceHash)
SELECT @Fixture,'P',p.KeyID,p.JCCo,
       HASHBYTES('SHA2_256',(SELECT p.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)),
       HASHBYTES('SHA2_256',COALESCE((SELECT b.KeyID FROM #MockBill AS b WHERE b.JBCo=p.JCCo
           AND b.Contract=p.Contract AND b.CustomerReference=p.CustomerPO ORDER BY b.KeyID FOR JSON PATH),N'[]'))
FROM #MockPO AS p WHERE p.KeyID=-3001;
INSERT #MockJournal (RunID,EntryType,KeyID,JCCo,TicketKeyID,PostHash,CostBeforeHash)
SELECT @Fixture,'C',c.KeyID,c.JCCo,c.JCFTKeyID,
       HASHBYTES('SHA2_256',(SELECT c.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)),
       HASHBYTES('SHA2_256',(SELECT c.JBBillStatus,c.JBBillMonth,c.JBBillNumber,c.ActualCost,c.ActualHours,c.ActualUnits
                             FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER))
FROM #MockCost AS c WHERE c.KeyID IN (-2001,-2002);
/*
    JF Electric Field Ticket rollback | DNBY Viewpoint

    Use with 03-Load-Ready-JF-Field-Tickets-With-Journal.sql. Run once
    with @RunID = NULL to list journaled loads. Set @RunID to the load
    to undo and review the preview. Set @Rollback = 1 for the actual undo.

    Run before the tickets are approved or used. An edited row, later
    billing activity, an outside reference, or changed ticket numbering
    blocks the entire undo. The journal remains as the audit record.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @RunID uniqueidentifier = 'ED8D3CE3-804F-4A79-8DE6-343768292457';
DECLARE @Rollback bit = 1;

IF DB_NAME() <> N'Viewpoint' THROW 51100, 'Select the Viewpoint database where the load ran.', 1;
IF @Rollback = 1 AND @@TRANCOUNT <> 0 THROW 51101, 'Run the undo in a fresh SSMS session.', 1;

IF OBJECT_ID('tempdb..#MockJournal','U') IS NULL
BEGIN
    SELECT '00 No journaled loads' AS ResultSet, 'Use the journal-enabled loader for new loads.' AS Finding;
    RETURN;
END;

IF @RunID IS NULL
BEGIN
    SELECT '00 Journaled loads' AS ResultSet, RunID, JCCo, RecordedAt AS LoadedAtUtc, RecordedBy,
           ExpectedPOs AS InsertedPOs, ExpectedTickets AS InsertedTickets, ExpectedCosts AS AssignedCosts,
           RolledBackAt AS RolledBackAtUtc
    FROM #MockJournal
    WHERE EntryType = 'R' ORDER BY RecordedAt DESC;
    RETURN;
END;

DROP TABLE IF EXISTS #JFUndo, #JFUndoIssue;
CREATE TABLE #JFUndoIssue (Reason varchar(150) NOT NULL, Entity varchar(15) NOT NULL, KeyID bigint NULL);

BEGIN TRY
    DECLARE @LockResult int, @Rows bigint, @JCCo tinyint,
        @PriorNext int, @LoadedNext int, @CurrentNext int, @AfterMaxKey bigint,
        @ExpectedPOs bigint, @ExpectedTickets bigint, @ExpectedCosts bigint, @LoadedAt datetime2(3);

    IF @Rollback = 1
    BEGIN
        BEGIN TRANSACTION;
        EXEC @LockResult = sys.sp_getapplock @Resource = 'JF Electric synthetic rollback fixture',
            @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0 THROW 51102, 'Could not lock the Field Ticket load and rollback.', 1;
    END;

    SELECT @JCCo = JCCo, @PriorNext = PriorNextNumber, @LoadedNext = AfterNextNumber,
           @AfterMaxKey = AfterMaxTicketKeyID, @LoadedAt = RecordedAt,
           @ExpectedPOs = ExpectedPOs, @ExpectedTickets = ExpectedTickets, @ExpectedCosts = ExpectedCosts
    FROM #MockJournal
    WHERE RunID = @RunID AND EntryType = 'R' AND KeyID = 0 AND RolledBackAt IS NULL;

    IF @JCCo IS NULL
    BEGIN
        IF @Rollback = 1 COMMIT TRANSACTION;
        SELECT '00 Inactive or unknown rollback run' AS ResultSet, @RunID AS RunID;
        RETURN;
    END;

    SELECT EntryType, KeyID, JCCo, TicketKeyID, TicketNumber, PriorTicketKeyID,
           PostHash, CostBeforeHash, BillReferenceHash
    INTO #JFUndo
    FROM #MockJournal
    WHERE RunID = @RunID AND EntryType IN ('T','P','C');

    IF @Rollback = 1
    BEGIN
        SELECT @CurrentNext = NextFieldTicket FROM #MockCompany WITH (UPDLOCK,HOLDLOCK) WHERE JCCo = @JCCo;
        SELECT @Rows = COUNT_BIG(*) FROM #MockTicket AS f WITH (UPDLOCK,HOLDLOCK)
            JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID;
        SELECT @Rows = COUNT_BIG(*) FROM #MockPO AS p WITH (UPDLOCK,HOLDLOCK)
            JOIN #JFUndo AS u ON u.EntryType = 'P' AND u.KeyID = p.KeyID;
        SELECT @Rows = COUNT_BIG(*) FROM #MockCost AS c WITH (UPDLOCK,HOLDLOCK)
            JOIN #JFUndo AS u ON u.EntryType = 'C' AND u.KeyID = c.KeyID;
    END
    ELSE
        SELECT @CurrentNext = NextFieldTicket FROM #MockCompany WHERE JCCo = @JCCo;

    IF NOT EXISTS (SELECT 1 FROM #MockCompany WHERE JCCo = @JCCo)
        INSERT #JFUndoIssue VALUES ('The company from the load run is missing', 'Company', @JCCo);

    IF @ExpectedPOs IS NULL OR @ExpectedTickets IS NULL OR @ExpectedCosts IS NULL
        OR @ExpectedPOs <> (SELECT COUNT_BIG(*) FROM #JFUndo WHERE EntryType = 'P')
        OR @ExpectedTickets <> (SELECT COUNT_BIG(*) FROM #JFUndo WHERE EntryType = 'T')
        OR @ExpectedCosts <> (SELECT COUNT_BIG(*) FROM #JFUndo WHERE EntryType = 'C')
        OR EXISTS (SELECT 1 FROM #JFUndo WHERE JCCo <> @JCCo OR PostHash IS NULL
                      OR (EntryType = 'T' AND (TicketNumber IS NULL OR TicketNumber < 1)))
        INSERT #JFUndoIssue VALUES ('Journal row counts or fingerprints are incomplete', 'Run', NULL);

    INSERT #JFUndoIssue
    SELECT 'Ticket is missing, edited or has changed status', 'Ticket', u.KeyID
    FROM #JFUndo AS u LEFT JOIN #MockTicket AS f ON f.KeyID = u.KeyID
    WHERE u.EntryType = 'T' AND (f.KeyID IS NULL OR f.JCCo <> @JCCo OR f.FieldTicket <> u.TicketNumber
        OR ISNULL(f.Status,'') NOT IN ('O','B')
        OR u.PostHash <> HASHBYTES('SHA2_256',
            (SELECT f.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)));

    INSERT #JFUndoIssue
    SELECT 'Cost is missing, edited, billed after load or on a different ticket', 'Cost', u.KeyID
    FROM #JFUndo AS u LEFT JOIN #MockCost AS c ON c.KeyID = u.KeyID
    WHERE u.EntryType = 'C' AND (c.KeyID IS NULL OR c.JCCo <> @JCCo OR c.JCFTKeyID IS NULL
        OR u.TicketKeyID IS NULL OR c.JCFTKeyID <> u.TicketKeyID OR u.PriorTicketKeyID IS NOT NULL
        OR u.CostBeforeHash IS NULL
        OR NOT EXISTS (SELECT 1 FROM #JFUndo AS t WHERE t.EntryType = 'T' AND t.KeyID = u.TicketKeyID)
        OR u.PostHash <> HASHBYTES('SHA2_256',
            (SELECT c.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)));

    INSERT #JFUndoIssue
    SELECT DISTINCT 'An additional JCCD cost now uses the ticket', 'Ticket', t.KeyID
    FROM #JFUndo AS t JOIN #MockCost AS c WITH (HOLDLOCK) ON c.JCFTKeyID = t.KeyID
    WHERE t.EntryType = 'T'
      AND NOT EXISTS (SELECT 1 FROM #JFUndo AS u WHERE u.EntryType = 'C' AND u.KeyID = c.KeyID AND u.TicketKeyID = t.KeyID);

    INSERT #JFUndoIssue
    SELECT 'PO is missing, was edited or its JB references changed', 'PO', u.KeyID
    FROM #JFUndo AS u LEFT JOIN #MockPO AS p ON p.KeyID = u.KeyID
    WHERE u.EntryType = 'P' AND (p.KeyID IS NULL OR p.JCCo <> @JCCo OR u.BillReferenceHash IS NULL
       OR u.PostHash <> HASHBYTES('SHA2_256',(SELECT p.* FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER))
       OR u.BillReferenceHash <> HASHBYTES('SHA2_256',COALESCE((
           SELECT b.KeyID FROM #MockBill AS b WITH (HOLDLOCK)
           WHERE b.JBCo = p.JCCo AND b.Contract = p.Contract AND b.CustomerReference = p.CustomerPO
           ORDER BY b.KeyID FOR JSON PATH), N'[]')));

    INSERT #JFUndoIssue
    SELECT DISTINCT 'A ticket outside this run uses the PO', 'PO', p.KeyID
    FROM #JFUndo AS u
    JOIN #MockPO AS p ON p.KeyID = u.KeyID
    JOIN #MockTicket AS f WITH (HOLDLOCK) ON f.JCCo = p.JCCo AND f.Contract = p.Contract AND f.CustomerPO = p.CustomerPO
    WHERE u.EntryType = 'P'
      AND NOT EXISTS (SELECT 1 FROM #JFUndo AS t WHERE t.EntryType = 'T' AND t.KeyID = f.KeyID);

    IF EXISTS (
        SELECT 1 FROM sys.foreign_keys
        WHERE referenced_object_id IN (OBJECT_ID('#MockTicket'),OBJECT_ID('#MockPO'))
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
                EXEC sys.sp_executesql @ReadSQL, N'@co tinyint, @tbl sysname', @co = @JCCo, @tbl = @TableName;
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
        OR EXISTS (SELECT 1 FROM #MockTicket WITH (HOLDLOCK) WHERE JCCo = @JCCo AND KeyID > @AfterMaxKey)
        OR EXISTS (SELECT 1 FROM #MockJournal
                   WHERE EntryType = 'R' AND JCCo = @JCCo AND RunID <> @RunID
                     AND RolledBackAt IS NULL AND RecordedAt > @LoadedAt
                     AND (PriorNextNumber <> AfterNextNumber
                          OR (PriorNextNumber IS NULL AND AfterNextNumber IS NOT NULL)
                          OR (PriorNextNumber IS NOT NULL AND AfterNextNumber IS NULL)))
    )
        INSERT #JFUndoIssue VALUES ('Ticket numbering changed after this load', 'Company', @JCCo);

    SELECT '01 Rollback preview' AS ResultSet, @RunID AS RunID, @JCCo AS JCCo,
           @ExpectedCosts AS CostLinks, @ExpectedTickets AS Tickets, @ExpectedPOs AS CustomerPOs,
           @RestoreCounter AS RestoreTicketNumberSetting,
           (SELECT COUNT_BIG(*) FROM #JFUndoIssue) AS BlockingIssues;
    SELECT '02 Blocking issues' AS ResultSet, * FROM #JFUndoIssue ORDER BY Entity, KeyID, Reason;
    SELECT '03 Journaled records' AS ResultSet, EntryType, KeyID, TicketKeyID, TicketNumber
    FROM #JFUndo ORDER BY EntryType, KeyID;

    IF @Rollback = 0 RETURN;
    IF EXISTS (SELECT 1 FROM #JFUndoIssue) THROW 51103, 'Undo held. Resolve the preview exceptions first.', 1;

    /* Vista's delete trigger and assignment procedure require an open ticket. */
    UPDATE f SET Status = 'O', JBBillMonth = NULL, JBBillNumber = NULL
    FROM #MockTicket AS f JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID
    WHERE f.Status = 'B';

    DECLARE @Keys dbo.tvpBigIntValues;
    INSERT @Keys (ID) SELECT KeyID FROM #JFUndo WHERE EntryType = 'C';
    IF EXISTS (SELECT 1 FROM @Keys)
    BEGIN
        DECLARE @ReturnCode int, @Message varchar(255), @Error nvarchar(320);
        UPDATE c SET JCFTKeyID = NULL FROM #MockCost AS c JOIN @Keys AS k ON k.ID = c.KeyID; SET @ReturnCode = 0;
        IF @ReturnCode <> 0
        BEGIN
            SET @Error = CONCAT('Vista could not clear the cost ticket links. ', @Message);
            THROW 51104, @Error, 1;
        END;
    END;

    IF EXISTS (
        SELECT 1 FROM #JFUndo AS u LEFT JOIN #MockCost AS c ON c.KeyID = u.KeyID
        WHERE u.EntryType = 'C' AND (c.KeyID IS NULL OR c.JCFTKeyID IS NOT NULL
           OR u.CostBeforeHash <> HASHBYTES('SHA2_256',(
                SELECT c.JBBillStatus, c.JBBillMonth, c.JBBillNumber, c.ActualCost, c.ActualHours, c.ActualUnits
                FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER)))
    ) THROW 51105, 'Cost links or billing amounts did not reconcile after undo.', 1;

    DELETE f FROM #MockTicket AS f JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID;
    DELETE p FROM #MockPO AS p JOIN #JFUndo AS u ON u.EntryType = 'P' AND u.KeyID = p.KeyID;
    IF @RestoreCounter = 1
        UPDATE #MockCompany SET NextFieldTicket = @PriorNext WHERE JCCo = @JCCo;

    IF EXISTS (SELECT 1 FROM #MockTicket AS f JOIN #JFUndo AS u ON u.EntryType = 'T' AND u.KeyID = f.KeyID)
       OR EXISTS (SELECT 1 FROM #MockPO AS p JOIN #JFUndo AS u ON u.EntryType = 'P' AND u.KeyID = p.KeyID)
       OR (@RestoreCounter = 1 AND NOT EXISTS (
            SELECT NextFieldTicket FROM #MockCompany WHERE JCCo = @JCCo INTERSECT SELECT @PriorNext))
       THROW 51106, 'The tickets, POs, or numbering setting did not reconcile.', 1;

    UPDATE #MockJournal
    SET RolledBackAt = SYSUTCDATETIME(), RolledBackBy = ORIGINAL_LOGIN()
    WHERE RunID = @RunID AND EntryType = 'R' AND KeyID = 0;

    COMMIT TRANSACTION;
    SELECT '04 Rollback committed' AS ResultSet, @RunID AS RunID,
           @ExpectedCosts AS CostLinksCleared, @ExpectedTickets AS TicketsRemoved,
           @ExpectedPOs AS POsRemoved, @RestoreCounter AS NumberingRestored;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

IF (SELECT COUNT_BIG(*) FROM #MockTicket) <> 1 OR NOT EXISTS (SELECT 1 FROM #MockTicket WHERE KeyID=-1020)
   OR (SELECT COUNT_BIG(*) FROM #MockPO) <> 1 OR NOT EXISTS (SELECT 1 FROM #MockPO WHERE KeyID=-3010)
   OR EXISTS (SELECT 1 FROM #MockCost WHERE KeyID IN (-2001,-2002) AND JCFTKeyID IS NOT NULL)
   OR NOT EXISTS (SELECT 1 FROM #MockCost WHERE KeyID=-2002 AND JBBillNumber=574 AND ActualCost=125)
   OR NOT EXISTS (SELECT 1 FROM #MockCompany WHERE NextFieldTicket=2147000000)
   OR NOT EXISTS (SELECT 1 FROM #MockJournal WHERE RunID=@Fixture AND EntryType='R' AND RolledBackAt IS NOT NULL)
THROW 51999, 'Synthetic rollback failed.', 1;
SELECT 'Fixture verification' AS ResultSet, 'Rollback restored balances and links and kept unrelated rows.' AS Finding;