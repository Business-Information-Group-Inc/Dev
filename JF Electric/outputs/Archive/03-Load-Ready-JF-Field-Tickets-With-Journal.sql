/*
    JF Electric partial Field Ticket load | DNBY Viewpoint

    Fill the three input tables with approved mappings. Keep GroupCode stable
    across reruns and supply the approved total number of costs for each group.
    One group is one ticket. Groups can share a contract or historical bill.
    Run 01-Plan-JF-Field-Tickets.sql to collect source and destination key data.

    Use @Apply = 0 to preview. Review the held and ready result sets. Apply
    inserts the ready POs and complete ticket groups in one transaction.
    A conflict in any cost holds its entire ticket group. A PO issue holds
    only that PO and its dependent ticket groups. An unexpected apply failure
    rolls back the ready subset. Enable @FinalizeHistorical after its
    migration-only status update is approved. Historical costs must already
    point to an AR-interfaced bill on the converted contract.

    New unbilled tickets start Open. Approve them in Vista before the client
    initializes its T&M billing. This script leaves JB and JCCD billing
    fields alone. It uses Vista's allocator and cost assignment procedure.

    New tickets get Owner Job No from the legacy Customer Reference or a single
    work order extracted from the legacy job description. Review the Owner Job
    No preview for any values left blank.

    Use this journal-enabled version for all reversible loads. Apply creates
    the custom journal if needed and commits its undo records with the load.
    Save the returned RunID for 04-Rollback-JF-Field-Tickets.sql.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @Apply bit = 0;
DECLARE @FinalizeHistorical bit = 0;
DECLARE @TargetJCCo tinyint = 230;
DECLARE @MarkerPrefix varchar(40) = 'JF Electric Field Ticket load/';
DECLARE @DescriptionDelimiters varchar(40) = CHAR(9) + CHAR(10) + CHAR(13) + '.,;:()[]{}#&+!?"''-\';
DECLARE @RunID uniqueidentifier = NEWID();
DECLARE @NextTicketBefore int;

IF DB_NAME() <> N'Viewpoint'
    THROW 51000, 'Select the intended Viewpoint database.', 1;
IF @Apply = 1 AND @@TRANCOUNT <> 0
    THROW 51001, 'Run apply mode in a fresh SSMS connection without an outer transaction.', 1;

DROP TABLE IF EXISTS #JFFTPO, #JFFTTicket, #JFFTCostInput, #JFFTCost, #JFFTWork, #JFFTCheck,
                     #JFFTIssue, #JFFTPOSelection, #JFFTTicketSelection, #JFFTCostTypeMap;
DROP TABLE IF EXISTS #JFFTOwnerJobNo;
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

/* Use the confirmed company 230 PO number instead of the legacy Owner PO note. */
IF @TargetJCCo = 230
BEGIN
    UPDATE #JFFTTicket
    SET CustomerPO = 'P3130383', AllowPOOverride = 1
    WHERE Contract = '2721004.00'
      AND LTRIM(RTRIM(CustomerPO)) = 'Changed to P3130383';

    DELETE FROM #JFFTPO
    WHERE Contract = '2721004.00'
      AND LTRIM(RTRIM(CustomerPO)) = 'Changed to P3130383';
END;

/* These additional unbilled groups have an approved blank customer PO. */
IF @TargetJCCo = 230
BEGIN
    UPDATE t
    SET AllowPOOverride = 1
    FROM #JFFTTicket AS t
    JOIN (VALUES
        ('MOCK-U-1-2233035.74-2620001.00'),
        ('MOCK-U-1-2243876.80-2620002.00'),
        ('MOCK-U-1-2243877.07-2620002.00'),
        ('MOCK-U-1-2243890.86-2620002.00'),
        ('MOCK-U-1-2243893.35-2620002.00'),
        ('MOCK-U-1-2253889.41-2721004.00'),
        ('MOCK-U-1-2263050.10-2720001.00'),
        ('MOCK-U-1-2263085.64-2721002.00'),
        ('MOCK-U-1-2263085.65-2720002.00'),
        ('MOCK-U-1-2263085.66-2720002.00'),
        ('MOCK-U-1-2263085.71-2720002.00'),
        ('MOCK-U-1-2263825.48-2721004.00'),
        ('MOCK-U-1-2263825.57-2721004.00'),
        ('MOCK-U-1-2263825.99-2721004.00'),
        ('MOCK-U-1-2263826.08-2721004.00'),
        ('MOCK-U-1-2263826.51-2721004.00'),
        ('MOCK-U-1-2263830.00-2721004.00'),
        ('MOCK-U-1-2263850.19-2721004.00'),
        ('MOCK-U-1-2263850.74-2721004.00'),
        ('MOCK-U-1-2263857.25-2721004.00'),
        ('MOCK-U-1-2263857.59-2721004.00'),
        ('MOCK-U-1-2263858.46-2721004.00'),
        ('MOCK-U-1-2263858.48-2721004.00'),
        ('MOCK-U-1-2263858.59-2721004.00'),
        ('MOCK-U-1-2263858.65-2721004.00'),
        ('MOCK-U-1-2263858.67-2721004.00'),
        ('MOCK-U-1-2263858.70-2721004.00'),
        ('MOCK-U-1-2263858.82-2721004.00'),
        ('MOCK-U-1-2263858.84-2721004.00'),
        ('MOCK-U-1-2263884.84-2721002.00'),
        ('MOCK-U-1-2263885.17-2721002.00'),
        ('MOCK-U-1-2263885.32-2721002.00'),
        ('MOCK-U-1-2263885.35-2721002.00'),
        ('MOCK-U-1-2263885.36-2721002.00')
    ) AS approved(GroupCode) ON approved.GroupCode = t.GroupCode
    WHERE t.Bucket = 'U' AND t.CustomerPO IS NULL;
END;

SELECT DISTINCT LegacyCostKeyID, TargetCostKeyID, GroupCode
INTO #JFFTCost FROM #JFFTCostInput;

IF NOT EXISTS (SELECT 1 FROM #JFFTTicket)
   AND NOT EXISTS (SELECT 1 FROM #JFFTCost)
   AND NOT EXISTS (SELECT 1 FROM #JFFTPO)
BEGIN
    SELECT '00 No approved inputs supplied' AS ResultSet, @Apply AS ApplyMode, @TargetJCCo AS TargetJCCo,
           CONVERT(bigint,0) AS ReadyTickets, CONVERT(bigint,0) AS ReadyPOs,
           COUNT_BIG(DISTINCT x.NewContract) AS FlaggedDestinationContracts,
           COUNT_BIG(DISTINCT cm.Contract) AS ExistingFlaggedDestinationContracts
    FROM dbo.budCrossRefJCContract AS x
    LEFT JOIN dbo.bJCCM AS cm ON cm.JCCo = x.NewJCCo AND cm.Contract = x.NewContract
    WHERE x.FT = 'Y' AND x.NewJCCo = @TargetJCCo;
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

BEGIN TRY
    IF @Apply = 1
    BEGIN
        BEGIN TRANSACTION;
        DECLARE @LockResult int, @LockRows bigint;
        EXEC @LockResult = sys.sp_getapplock @Resource = 'JF Electric Field Ticket load',
             @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0 THROW 51003, 'Could not lock the Field Ticket load.', 1;

        SELECT @LockRows = COUNT_BIG(*) FROM dbo.bJCCO WITH (UPDLOCK,HOLDLOCK) WHERE JCCo = @TargetJCCo;
        IF @LockRows <> 1 THROW 51012, 'The target Vista company is missing or ambiguous.', 1;
        SELECT @NextTicketBefore = NextFieldTicket FROM dbo.bJCCO WHERE JCCo = @TargetJCCo;
        SELECT @LockRows = COUNT_BIG(*) FROM dbo.bJCCD AS c WITH (UPDLOCK,HOLDLOCK)
        JOIN #JFFTCost AS input ON input.TargetCostKeyID = c.KeyID;
    END;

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
    ) AS a;

    INSERT #JFFTIssue (Issue, GroupCode, Contract, CustomerPO)
    SELECT checks.Issue, t.GroupCode, t.Contract, t.CustomerPO
    FROM #JFFTWork AS t
    LEFT JOIN dbo.bJCCM AS cm ON cm.JCCo = @TargetJCCo AND cm.Contract = t.Contract
    LEFT JOIN dbo.bJBTM AS tm ON tm.JBCo = cm.JCCo AND tm.Template = cm.JBTemplate
    LEFT JOIN dbo.bJCJM AS j ON j.JCCo = @TargetJCCo AND j.Contract = t.Contract AND j.Job = t.TicketJob
    LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = @TargetJCCo AND p.Contract = t.Contract AND p.CustomerPO = t.CustomerPO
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
           t.TicketKeyID, dst.JCFTKeyID AS PriorTicketKeyID, dst.JBBillStatus AS PriorBillStatus,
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
                WHEN dst.JCFTKeyID IS NOT NULL AND (t.TicketKeyID IS NULL OR dst.JCFTKeyID <> t.TicketKeyID)
                    THEN 'Destination cost is already on another ticket'
                WHEN t.MatchCount = 1 AND dst.JCFTKeyID IS NULL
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
    LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = @TargetJCCo AND p.Contract = i.Contract AND p.CustomerPO = i.CustomerPO;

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
    LEFT JOIN #JFFTPO AS proposedPO ON proposedPO.Contract = t.Contract AND proposedPO.CustomerPO = t.CustomerPO
    GROUP BY picked.Selection, t.GroupCode, t.Contract, t.TicketJob, t.CustomerPO, t.Bucket, t.BillMonth, t.BillNumber,
             t.ExpectedCostRows,
             t.FieldTicket, COALESCE(po.SeparateInvoiceYN, proposedPO.SeparateInvoiceYN)
    ORDER BY picked.Selection, t.Contract, t.Bucket, t.GroupCode;

    SELECT '04 PO selection' AS ResultSet, Selection, Contract, CustomerPO
    FROM #JFFTPOSelection ORDER BY Selection, Contract, CustomerPO;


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

    IF @Apply = 0 RETURN;
    IF NOT EXISTS (SELECT 1 FROM #JFFTPOSelection WHERE Selection = 'READY')
       AND NOT EXISTS (SELECT 1 FROM #JFFTTicketSelection WHERE Selection = 'READY')
    BEGIN
        COMMIT TRANSACTION;
        SELECT '05 No eligible inserts' AS ResultSet, 0 AS AppliedPOs, 0 AS AppliedTickets;
        RETURN;
    END;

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
    SELECT '05 Rollback run ID' AS ResultSet, @RunID AS RunID,
           (SELECT COUNT_BIG(*) FROM @InsertedPOs) AS InsertedPOs,
           (SELECT COUNT_BIG(*) FROM #JFFTTicketSelection WHERE Selection = 'READY') AS InsertedTickets;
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
