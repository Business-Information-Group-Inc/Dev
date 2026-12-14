SET NOCOUNT ON;
;WITH Flagged AS (
    SELECT DISTINCT NewJCCo AS MappedJCCo, NewContract
    FROM dbo.budCrossRefJCContract WHERE FT='Y'
)
SELECT '01 Contract check by company' AS ResultSet, a.JCCo, COUNT_BIG(*) AS ContractCodesChecked,
       COUNT_BIG(c.KeyID) AS ContractsPresent,
       SUM(setup.Jobs) AS Jobs, SUM(po.CustomerPOs) AS CustomerPOs,
       SUM(ticket.Tickets) AS Tickets, SUM(billing.Bills) AS JBBills
FROM (SELECT DISTINCT NewContract FROM Flagged) AS map
CROSS JOIN (VALUES (130),(230)) AS a(JCCo)
LEFT JOIN dbo.bJCCM AS c ON c.JCCo=a.JCCo AND c.Contract=map.NewContract
OUTER APPLY (SELECT COUNT_BIG(*) AS Jobs FROM dbo.bJCJM AS j WHERE j.JCCo=a.JCCo AND j.Contract=map.NewContract) AS setup
OUTER APPLY (SELECT COUNT_BIG(*) AS CustomerPOs FROM dbo.vJCCMPO AS p WHERE p.JCCo=a.JCCo AND p.Contract=map.NewContract) AS po
OUTER APPLY (SELECT COUNT_BIG(*) AS Tickets FROM dbo.vJCFT AS t WHERE t.JCCo=a.JCCo AND t.Contract=map.NewContract) AS ticket
OUTER APPLY (SELECT COUNT_BIG(*) AS Bills FROM dbo.bJBIN AS h WHERE h.JBCo=a.JCCo AND h.Contract=map.NewContract) AS billing
GROUP BY a.JCCo ORDER BY a.JCCo;
SELECT '02 Flag destination counts' AS ResultSet, NewJCCo, COUNT_BIG(*) AS FlaggedContracts,
       COUNT_BIG(DISTINCT NewContract) AS DestinationContractCodes
FROM dbo.budCrossRefJCContract WHERE FT='Y' GROUP BY NewJCCo ORDER BY NewJCCo;