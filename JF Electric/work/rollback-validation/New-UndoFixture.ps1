$ErrorActionPreference = 'Stop'
$folder = (Resolve-Path -LiteralPath './rollback-work').Path
$source = [IO.File]::ReadAllText((Join-Path $folder '04-Rollback-JF-Field-Tickets.sql'))
$sample = $source.Replace("OBJECT_ID(N'dbo.JFFieldTicketLoadJournal', 'U')", "OBJECT_ID('tempdb..#MockJournal','U')")
$map = @{
    'dbo.JFFieldTicketLoadJournal' = '#MockJournal'
    'dbo.vJCFT' = '#MockTicket'
    'dbo.vJCCMPO' = '#MockPO'
    'dbo.bJCCD' = '#MockCost'
    'dbo.bJBIN' = '#MockBill'
    'dbo.bJCCO' = '#MockCompany'
    'JF Electric Field Ticket load' = 'JF Electric synthetic rollback fixture'
}
foreach ($from in $map.Keys) { $sample = $sample.Replace($from, $map[$from]) }
$sample = $sample.Replace('DECLARE @RunID uniqueidentifier = NULL;', "DECLARE @RunID uniqueidentifier = 'ED8D3CE3-804F-4A79-8DE6-343768292457';")
$native = [regex]'EXEC @ReturnCode = dbo\.vspJCCDChangeFieldTicket @JCCo = @JCCo, @JCFTKeyID = NULL,\s+@KeyIDs = @Keys, @ClearFieldTicket = ''Y'', @msg = @Message OUTPUT;'
if ($native.Matches($sample).Count -ne 1) { throw 'Native cost procedure simulation did not match exactly once.' }
$sample = $native.Replace($sample, 'UPDATE c SET JCFTKeyID = NULL FROM #MockCost AS c JOIN @Keys AS k ON k.ID = c.KeyID; SET @ReturnCode = 0;')
if ($sample -match '(?i)(UPDATE|INSERT|DELETE)[^;\r\n]*dbo\.' -or $sample.Contains('EXEC @ReturnCode = dbo.')) {
    throw 'The fixture unexpectedly targets a permanent table or native mutating procedure.'
}

$seed = @'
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
'@
$assertion = @'
IF (SELECT COUNT_BIG(*) FROM #MockTicket) <> 1 OR NOT EXISTS (SELECT 1 FROM #MockTicket WHERE KeyID=-1020)
   OR (SELECT COUNT_BIG(*) FROM #MockPO) <> 1 OR NOT EXISTS (SELECT 1 FROM #MockPO WHERE KeyID=-3010)
   OR EXISTS (SELECT 1 FROM #MockCost WHERE KeyID IN (-2001,-2002) AND JCFTKeyID IS NOT NULL)
   OR NOT EXISTS (SELECT 1 FROM #MockCost WHERE KeyID=-2002 AND JBBillNumber=574 AND ActualCost=125)
   OR NOT EXISTS (SELECT 1 FROM #MockCompany WHERE NextFieldTicket=2147000000)
   OR NOT EXISTS (SELECT 1 FROM #MockJournal WHERE RunID=@Fixture AND EntryType='R' AND RolledBackAt IS NOT NULL)
THROW 51999, 'Synthetic rollback failed.', 1;
SELECT 'Fixture verification' AS ResultSet, 'Rollback restored balances and links and kept unrelated rows.' AS Finding;
'@
$nl = [Environment]::NewLine
[IO.File]::WriteAllText((Join-Path $folder 'undo-fixture-apply.sql'),
    $seed + $nl + $sample.Replace('DECLARE @Rollback bit = 0;', 'DECLARE @Rollback bit = 1;') + $nl + $assertion)
$change = "UPDATE #MockTicket SET Notes = 'User edit after load' WHERE KeyID = -1001;" + $nl +
          "INSERT #MockCost VALUES (-2100,250,-1002,NULL,NULL,NULL,12,0,0);" + $nl +
          "INSERT #MockBill VALUES (-69,250,'TEST.00','PO-1');" + $nl
[IO.File]::WriteAllText((Join-Path $folder 'undo-fixture-hold.sql'), $seed + $nl + $change + $sample)
