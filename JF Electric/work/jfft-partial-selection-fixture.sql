SET NOCOUNT ON;
DECLARE @TargetJCCo int = 130;
CREATE TABLE #JFFTPO (Contract varchar(10), CustomerPO varchar(30));
CREATE TABLE #JFFTWork (GroupCode varchar(80), TicketKeyID bigint);
CREATE TABLE #JFFTIssue (GroupCode varchar(80), LegacyCostKeyID bigint, Contract varchar(10), CustomerPO varchar(30));
INSERT #JFFTPO VALUES ('TEST-KEY','PO-READY'),('TEST-KEY','PO-HELD');
INSERT #JFFTWork VALUES ('TICKET-READY', NULL), ('TICKET-HELD', NULL), ('TICKET-EXISTING',1);
INSERT #JFFTIssue VALUES (NULL,NULL,'TEST-KEY','PO-HELD'),('TICKET-HELD',1,'TEST-KEY','PO-HELD');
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

SELECT '01 Isolated PO selection' AS ResultSet, CustomerPO, Selection FROM #JFFTPOSelection ORDER BY CustomerPO;
SELECT '02 Isolated ticket selection' AS ResultSet, GroupCode, Selection FROM #JFFTTicketSelection ORDER BY GroupCode;