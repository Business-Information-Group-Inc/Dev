
SELECT 'Candidate PO setup' AS ResultSet, s.NewJCCo, s.NewContract, s.LegacyPO AS CustomerPO,
       COUNT_BIG(*) AS LegacyContracts,
       CASE WHEN p.KeyID IS NULL THEN 'MISSING' WHEN p.InactiveYN = 'Y' THEN 'INACTIVE' ELSE 'PRESENT' END AS POState,
       p.LimitAmt, p.SeparateInvoiceYN
FROM #FTReadyContract AS s
LEFT JOIN dbo.vJCCMPO AS p ON p.JCCo = s.NewJCCo AND p.Contract = s.NewContract AND p.CustomerPO = s.LegacyPO
WHERE s.LegacyPO IS NOT NULL
GROUP BY s.NewJCCo, s.NewContract, s.LegacyPO, p.KeyID, p.InactiveYN, p.LimitAmt, p.SeparateInvoiceYN
ORDER BY s.NewJCCo, s.NewContract, s.LegacyPO;

IF @ReviewLegacyJob IS NOT NULL OR @ExportAllCandidateKeys = 1
BEGIN
    SELECT 'Manifest candidate source costs' AS ResultSet,
           c.CostKeyID AS LegacyCostKeyID, c.JCCo AS LegacyJCCo, c.Job AS LegacyJob,
           c.Contract AS LegacyContract, c.Mth AS LegacyCostMonth, c.CostTrans AS LegacyCostTrans,
           c.Phase AS LegacyPhase, c.CostType AS LegacyCostType, c.ActualCost,
           s.LegacyPO, c.NewJCCo AS RequiredJCCo, c.NewContract AS RequiredContract,
           c.JBBillMonth AS LegacyBillMonth, c.JBBillNumber AS LegacyBillNumber,
           IFI.BillEvidence AS LegacyBillEvidence,
           CASE WHEN IFI.BillEvidence = 'AR INTERFACED' THEN 'B'
                WHEN ISNULL(c.JBBillStatus,'0') = '0' AND c.JBBillMonth IS NULL
                     AND ISNULL(c.JBBillNumber,0) = 0 AND c.TicketableSource = 1
                     AND NOT EXISTS (
                        SELECT 1 FROM CV_Viewpoint_Source.dbo.bJBIJ AS b
                        WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
                     ) THEN 'U' END AS CandidateBucket,
           CONVERT(bigint,NULL) AS TargetCostKeyID
    FROM #FTSourceCost AS c
    LEFT JOIN #FTVerifiedSourceBill AS IFI ON IFI.CostKeyID = c.CostKeyID
    JOIN #FTReadyContract AS s ON s.OldJCCo = c.JCCo
        AND s.OldContract = c.Contract COLLATE DATABASE_DEFAULT
    WHERE (@ReviewLegacyJob IS NULL OR c.Job = @ReviewLegacyJob)
    ORDER BY c.Job, c.Mth, c.CostTrans;
END;

IF @ReviewDestinationContract IS NOT NULL
BEGIN
    SELECT 'Destination cost keys for approved matching' AS ResultSet, c.KeyID AS TargetCostKeyID,
           c.JCCo, j.Contract, c.Job, c.Phase, c.CostType, c.Mth, c.CostTrans, c.ActualCost, c.ActualHours,
           c.ActualUnits, c.JBBillStatus, c.JBBillMonth, c.JBBillNumber, c.JCFTKeyID
    FROM dbo.bJCCD AS c
    JOIN dbo.bJCJM AS j ON j.JCCo = c.JCCo AND j.Job = c.Job
    WHERE j.JCCo = @ReviewDestinationJCCo AND j.Contract = @ReviewDestinationContract
    ORDER BY c.Job, c.Mth, c.CostTrans;
END;
