SET NOCOUNT ON;

SELECT '01 Catalog column availability' AS ResultSet, 'Viewpoint' AS CatalogName,
       OBJECT_ID('dbo.bJCCM','U') AS ContractTable, COL_LENGTH('dbo.bJCCM','udOwnerPO') AS OwnerPOBytes,
       OBJECT_ID('dbo.bJCCD','U') AS CostTable, OBJECT_ID('dbo.bJBIJ','U') AS BridgeTable,
       OBJECT_ID('dbo.bJBIN','U') AS BillHeaderTable
UNION ALL
SELECT '01 Catalog column availability', 'CV_Viewpoint_Source',
       OBJECT_ID('CV_Viewpoint_Source.dbo.bJCCM','U'), COL_LENGTH('CV_Viewpoint_Source.dbo.bJCCM','udOwnerPO'),
       OBJECT_ID('CV_Viewpoint_Source.dbo.bJCCD','U'), OBJECT_ID('CV_Viewpoint_Source.dbo.bJBIJ','U'),
       OBJECT_ID('CV_Viewpoint_Source.dbo.bJBIN','U');

SELECT '02 Current company 1 profile' AS ResultSet, Bucket, COUNT_BIG(*) AS Contracts
FROM (
    SELECT CASE
        WHEN Customer IN (1355,1356) AND ContractStatus = '1' AND DefaultBillType = 'T'
            THEN 'Requested customer open T&M'
        WHEN Customer IN (1355,1356) THEN 'Requested customer other'
        ELSE 'Other customers' END AS Bucket
    FROM dbo.bJCCM WHERE JCCo = 1
) AS c GROUP BY Bucket;

SELECT '03 Sample link exceptions by bridge state' AS ResultSet, c.JBBillStatus, x.HasBridge,
       x.BridgeStatus, x.HasLineAndSeq, COUNT_BIG(*) AS Costs
FROM dbo.bJCCD AS c
OUTER APPLY (
    SELECT CONVERT(bit,1) AS HasBridge, j.BillStatus AS BridgeStatus,
           CONVERT(bit, CASE WHEN j.Line IS NOT NULL AND j.Seq IS NOT NULL THEN 1 ELSE 0 END) AS HasLineAndSeq
    FROM dbo.bJBIJ AS j
    WHERE j.JBCo = c.JCCo AND j.JCMonth = c.Mth AND j.JCTrans = c.CostTrans
      AND j.BillMonth = c.JBBillMonth AND j.BillNumber = c.JBBillNumber
) AS x
WHERE c.JCCo = 130 AND c.Job = '2000000.01' AND c.JBBillMonth = '20260801' AND c.JBBillNumber = 826
GROUP BY c.JBBillStatus, x.HasBridge, x.BridgeStatus, x.HasLineAndSeq
ORDER BY c.JBBillStatus, x.HasBridge;

SELECT '04 Known sample bill and JCFT view' AS ResultSet, h.JBCo, h.BillMonth, h.BillNumber,
       h.BillType, h.Contract, h.ARTrans, h.InvStatus, v.FieldTicket, v.Line, v.KeyID AS TicketKeyID
FROM dbo.bJBIN AS h
LEFT JOIN dbo.JBTMBillLineTickets AS v ON v.JBCo = h.JBCo AND v.BillMonth = h.BillMonth
    AND v.BillNumber = h.BillNumber
WHERE h.JBCo = 130 AND h.BillMonth = '20260801' AND h.BillNumber = 826;

SELECT TOP (8) '05 Posted cost examples in current Viewpoint' AS ResultSet, h.JBCo, h.Contract,
       h.BillMonth, h.BillNumber, h.ARTrans, j.JCMonth, j.JCTrans, j.Line, j.Seq, j.BillStatus,
       c.JBBillStatus, c.Job, c.JCFTKeyID, f.FieldTicket
FROM dbo.bJBIN AS h
JOIN dbo.bJBIJ AS j ON j.JBCo = h.JBCo AND j.BillMonth = h.BillMonth AND j.BillNumber = h.BillNumber
JOIN dbo.bJBID AS d ON d.JBCo = j.JBCo AND d.BillMonth = j.BillMonth AND d.BillNumber = j.BillNumber
    AND d.Line = j.Line AND d.Seq = j.Seq
JOIN dbo.bJCCD AS c ON c.JCCo = j.JBCo AND c.Mth = j.JCMonth AND c.CostTrans = j.JCTrans
    AND c.JBBillMonth = j.BillMonth AND c.JBBillNumber = j.BillNumber
LEFT JOIN dbo.vJCFT AS f ON f.KeyID = c.JCFTKeyID
WHERE h.JBCo IN (1,130) AND h.BillType = 'T' AND h.ARTrans IS NOT NULL
  AND j.BillStatus = 1 AND c.JBBillStatus = '1';

IF OBJECT_ID('CV_Viewpoint_Source.dbo.bJCCM','U') IS NOT NULL
AND OBJECT_ID('CV_Viewpoint_Source.dbo.bJCJM','U') IS NOT NULL
AND OBJECT_ID('CV_Viewpoint_Source.dbo.bJCCD','U') IS NOT NULL
AND OBJECT_ID('CV_Viewpoint_Source.dbo.bJBIJ','U') IS NOT NULL
AND OBJECT_ID('CV_Viewpoint_Source.dbo.bJBID','U') IS NOT NULL
AND OBJECT_ID('CV_Viewpoint_Source.dbo.bJBIN','U') IS NOT NULL
BEGIN
    EXEC sys.sp_executesql N'
        SELECT ''06 Source-catalog legacy scope'' AS ResultSet, cm.Customer, cm.JBTemplate,
               COUNT_BIG(DISTINCT cm.Contract) AS OpenTMContracts, COUNT_BIG(j.Job) AS Jobs,
               COUNT_BIG(DISTINCT CASE WHEN x.KeyID IS NOT NULL THEN cm.Contract END) AS CrosswalkContracts,
               COUNT_BIG(DISTINCT x.NewContract) AS DistinctTargetContractCodes
        FROM CV_Viewpoint_Source.dbo.bJCCM AS cm
        LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
        LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo
            AND x.OldContract = cm.Contract COLLATE DATABASE_DEFAULT
        WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356) AND cm.ContractStatus = ''1'' AND cm.DefaultBillType = ''T''
        GROUP BY cm.Customer, cm.JBTemplate ORDER BY cm.Customer, cm.JBTemplate;

        SELECT TOP (8) ''07 Source-catalog posted cost examples'' AS ResultSet,
               cm.Customer, cm.JCCo, cm.Contract, c.Job, h.BillMonth, h.BillNumber, h.ARTrans,
               j.JCMonth, j.JCTrans, j.Line, j.Seq, j.BillStatus, c.JBBillStatus,
               x.NewJCCo, x.NewContract
        FROM CV_Viewpoint_Source.dbo.bJCCM AS cm
        JOIN CV_Viewpoint_Source.dbo.bJBIN AS h ON h.JBCo = cm.JCCo AND h.Contract = cm.Contract
        JOIN CV_Viewpoint_Source.dbo.bJBIJ AS j ON j.JBCo = h.JBCo
            AND j.BillMonth = h.BillMonth AND j.BillNumber = h.BillNumber
        JOIN CV_Viewpoint_Source.dbo.bJBID AS d ON d.JBCo = j.JBCo AND d.BillMonth = j.BillMonth
            AND d.BillNumber = j.BillNumber AND d.Line = j.Line AND d.Seq = j.Seq
        JOIN CV_Viewpoint_Source.dbo.bJCCD AS c ON c.JCCo = j.JBCo AND c.Mth = j.JCMonth
            AND c.CostTrans = j.JCTrans AND c.JBBillMonth = j.BillMonth AND c.JBBillNumber = j.BillNumber
        JOIN CV_Viewpoint_Source.dbo.bJCJM AS job ON job.JCCo = c.JCCo AND job.Job = c.Job AND job.Contract = cm.Contract
        LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo
            AND x.OldContract = cm.Contract COLLATE DATABASE_DEFAULT
        WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356) AND cm.ContractStatus = ''1''
          AND cm.DefaultBillType = ''T'' AND h.BillType = ''T'' AND h.ARTrans IS NOT NULL
          AND j.BillStatus = 1 AND c.JBBillStatus = ''1'';';
END;
