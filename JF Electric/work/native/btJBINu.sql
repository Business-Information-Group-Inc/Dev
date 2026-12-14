CREATE  trigger [dbo].[btJBINu] on [dbo].[bJBIN] for UPDATE as
/*-----------------------------------------------------------------
* CREATED: ??
* MODIFIED: 
*		allenn 06/06/01 - include code to add HQ Master Audit entry
*		allenn 07/26/01 - edited code to add HQ Master Audit entry issue #13667
*     	kb 2/19/2 - issue #16147
*		kb 8/2/2 - issue #18143 - update Purge on JBIJ
*		TJL 11/06/02 - Issue #18740, Update Purge Flag in JBCC, JBMD, JBIT, JBIL, JBID
*		TJL 11/18/02 - Issue #17278, Allow changes to Bills in subledger closed months
*		RBT 08/05/03 - Issue #22019, Convert bDollar and bUnits to varchar(13) in auditing.
*		TJL 12/16/03 - Issue #21076, Update Previous ChgOrder Values automatically
*		TJL 03/15/04 - Issue #24051, Correct Keystring, Converted BillMonth
*		TJL 05/10/04 - Issue #24566, Correct incorrect (convert(varchar(), ____)) statements thru-out
*		TJL 05/10/04 - Issue #18944, Add HQMA Auditing for new JBIN.InvDescription field
*		TJL 07/30/04 - Issue #25260, Update ChgOrderAdds/Deds by BillGroup
*		TJL 09/15/06 - Issue #122473 (5x - 119946), Prevent JBIS trigger update to Future Bills CurrContract on Bill Purge
*		TJL 03/07/08 - Issue #127077, International Addresses
*		GG 06/16/08 - #128324 - fix Country/State validation 
*		TJL 07/14/08 - Issue #128287, JB International Sales Tax  
*		TJL 12/22/08 - Issue #129896, Add HQMA Audits for CertifiedDate, ClaimDate, and Certified fields
*		TJL 03/23/09 - Issue #128250, Allow Deleting Bills In Closed Mth
*		AJW 4/2/2015 TFS 119518 Only allow Status I to change to C or D
*		AJW 9/29/15 TFS 130241 Protect columns from updating on interfaced records.
*		AJW 9/29/15 TFS 278186 Protect columns from updating on interfaced records.
*		AR 08/10/2016 TFS 326848 - fixing ToString function performance issue
*       ZT 06/06/2019 VSTS 148794
*       ZT 06/24/2019 VSTS 148805
*		OD 09/08/2021 VSTS 349117 Do not need to update Login Name 
*     JayR 05/01/2024 VSTS 514457 Putting in more Bill Control options
*     JayR 08/13/2024 VSTS 514457 Make sure that when the insert trigger is running the new validation in the update trigger is skipped.
*	  RobS 02/04/2025 VSTS-579363 Add check to prevent an update that changes the Contract 
*     JayR 5/5/2025 - VSTS 498080 Switching to longer datatypes like bDollar2, bUnits2, bUnitCost2
*     JT   07/16/2026 - VSTS 651028 Added UniqueAttchID in the column which is allowed to update for the attachment upload issue.
*/----------------------------------------------------------------
    
declare @errmsg varchar(255), @numrows int, @validcnt int, @jbco bCompany, 
	@billmth bMonth, @billnum int, @glco bCompany, @lastmthsubclsd bMonth, 
	@invstatus char(1), @invcustgroup bGroup, @invcustomer bCustomer,
	@invcontract bContract, @invchgorderamt bDollar2, @openinsertcursor int,
	@rcode int, @prevupdateYN bYN, @billgroup bBillingGroup,
	@nullcnt int
    
select @numrows = @@rowcount,  @openinsertcursor = 0, @rcode = 0
if @numrows = 0 return
set nocount on
IF NOT EXISTS
(
	SELECT 1
    FROM dbo.vfColumnsUpdated(COLUMNS_UPDATED(), 'bJBIN')
    WHERE ColumnsUpdated NOT IN ('CreatedBy','ReadyforReviewID','SentToCustomersID','ApprovedforBillingID','DraftApprovedID','UniqueAttchID') --Add columns here that are allowed to be changed
)
BEGIN 
	RETURN;
END
IF EXISTS (
	SELECT 1
	FROM deleted d  --If the current user is assigned then we want to let the unassign themselves or move to a different user.
	  JOIN inserted i
		ON d.KeyID = i.KeyID
	  JOIN bJBCO JBCO 
		ON d.JBCo = JBCO.JBCo
	 WHERE ISNULL(i.IsInterfacing,'') <> 'Y'	--If we are interfacing then this restrict does not apply
	 AND ISNULL(d.IsInterfacing,'') <> 'Y'		--If we are interfacing then this restrict does not apply
	 AND TRIGGER_NESTLEVEL( OBJECT_ID('btJBINi') , 'AFTER' , 'DML' ) <= 0				--This update trigger can be called from the insert trigger so we don't want to stop that. 
	 AND CASE 
		WHEN d.AssignedTo IS NULL THEN 'Y'
		WHEN ORIGINAL_LOGIN() = d.AssignedTo THEN 'Y'
		WHEN ISNULL(JBCO.RestrictBillChangesByUser,'N') = 'N' THEN 'Y'
		WHEN EXISTS (SELECT 1 FROM HQRoleMember m WHERE m.Role = JBCO.AllBillsAccessRole AND m.UserName = ORIGINAL_LOGIN()) THEN 'Y'
		ELSE 'N' END = 'N'
	)
	BEGIN
		SET @errmsg = 'Bill is assigned to a different user';
		GOTO error;
	END;
IF EXISTS (
	SELECT 1
	FROM inserted i
		JOIN deleted d 
			ON i.KeyID = d.KeyID
		JOIN bJBCO JBCO 
		ON i.JBCo = JBCO.JBCo
	WHERE ISNULL(i.IsInterfacing,'') <> 'Y'  --If we are interfacing then this restrict does not apply
	AND ISNULL(d.IsInterfacing,'') <> 'Y'		--If we are interfacing then this restrict does not apply
	AND CASE 
		WHEN ISNULL(JBCO.ClosedMthBillControl,'N') = 'N' THEN 'Y'
		WHEN JBCO.ClosedMth IS NULL THEN 'Y'
		WHEN JBCO.ClosedMth < i.BillMonth THEN 'Y'
		WHEN EXISTS (SELECT 1 FROM HQRoleMember m WHERE m.Role = JBCO.JBBillAdminRole AND m.UserName = ORIGINAL_LOGIN()) THEN 'Y'	
		ELSE 'N' END = 'N'
	)
	BEGIN
		SET @errmsg = 'Cannot edit a bill in a closed month';
		GOTO error;
	END;
    
/*Issue 13667 (11/16/2001)*/
IF UPDATE(JBCo)
BEGIN
   	SELECT @errmsg = 'Cannot change JBCo'
   	GOTO error
END
    
IF UPDATE(BillMonth)
BEGIN
   	SELECT @errmsg = 'Cannot change BillMonth'
   	GOTO error
END
    
If Update(BillNumber)
BEGIN
   	SELECT @errmsg = 'Cannot change BillNumber'
   	GOTO error
END
IF UPDATE(Contract)
BEGIN
	SELECT @errmsg = 'Cannot update Contract'
	GOTO error
END
If Update(InvStatus) and exists(select 1 
	from inserted i 
	join deleted d on i.JBCo=d.JBCo and i.BillMonth=d.BillMonth and i.BillNumber=d.BillNumber
	where d.InvStatus <> i.InvStatus and d.InvStatus = 'I' and i.InvStatus not in ('D','C'))
	begin
	select @errmsg = 'Bill is in I-Interface status and can only be changed to C-Change or D-Delete'
   	GoTo error
	end
--TFS 130241 If interfaced don't allow certain interfaced columns to change
If exists(select 1 
	from inserted i 
	join deleted d on i.JBCo=d.JBCo and i.BillMonth=d.BillMonth and i.BillNumber=d.BillNumber
	where ( d.InvStatus in ('I','C','D') or i.InvStatus in ('I','C','D') ) and
	-- any AR related fields are changing reject record
    (
	    ISNULL(d.Invoice,'') <> ISNULL(i.Invoice,'')
	    or ISNULL(d.Contract,'') <> ISNULL(i.Contract,'')
	    or d.Customer <> i.Customer
	    or d.RecType <> i.RecType
    )) 
	begin
	select @errmsg = 'Bill is in I-Interface status.  Can not change invoice, customer, contract, or receivable type'
   	GoTo error
	end
   	
if update(BillState) or update(BillCountry)
	begin
	select @validcnt = count(1) 
	from dbo.bHQCountry c with (nolock) 
	join inserted i on i.BillCountry = c.Country
	select @nullcnt = count(1) from inserted where BillCountry is null
	if @validcnt + @nullcnt <> @numrows
		begin
		select @errmsg = 'Invalid Bill Country'
		goto error
		end
	-- validate Bill Country/State combinations
	select @validcnt = count(1) -- Country/State combos are unique
	from inserted i
	join dbo.bHQCO c (nolock) on c.HQCo = i.JBCo	-- join to get Default Country
	join dbo.bHQST s (nolock) on isnull(i.BillCountry,c.DefaultCountry) = s.Country and i.BillState = s.State
	select @nullcnt = count(1) from inserted where BillState is null
	if @validcnt + @nullcnt <> @numrows
		begin
		select @errmsg = 'Invalid Bill Country and State combination'
		goto error
		end
	end
if update(Purge)
	begin
	update dbo.bJBMD 
	set Purge = n.Purge, AuditYN = n.AuditYN	-- 'Y',  'N'
	from inserted n 
	join dbo.bJBMD m on n.JBCo = m.JBCo and n.BillMonth = m.BillMonth and n.BillNumber = m.BillNumber
	update dbo.bJBJE 
	set Purge = n.Purge, AuditYN = n.AuditYN
	from inserted n 
	join dbo.bJBJE e on n.JBCo = e.JBCo and n.BillMonth = e.BillMonth and n.BillNumber = e.BillNumber
	update dbo.bJBIS 
	set Purge = n.Purge, AuditYN = n.AuditYN 
	from inserted n 
	join dbo.bJBIS s on n.JBCo = s.JBCo and n.BillMonth = s.BillMonth and n.BillNumber = s.BillNumber
	update dbo.bJBCX 
	set Purge = n.Purge, AuditYN = n.AuditYN 
	from inserted n 
	join dbo.bJBCX x on n.JBCo = x.JBCo and n.BillMonth = x.BillMonth and n.BillNumber = x.BillNumber
	update dbo.bJBCC 
	set Purge = n.Purge, AuditYN = n.AuditYN 
	from inserted n 
	join dbo.bJBCC c on n.JBCo = c.JBCo and n.BillMonth = c.BillMonth and n.BillNumber = c.BillNumber
	update dbo.bJBIT 
	set Purge = n.Purge, AuditYN = n.AuditYN 
	from inserted n 
	join dbo.bJBIT t on n.JBCo = t.JBCo and n.BillMonth = t.BillMonth and n.BillNumber = t.BillNumber
	update dbo.bJBIL 
	set Purge = n.Purge, AuditYN = n.AuditYN 
	from inserted n 
	join dbo.bJBIL l on n.JBCo = l.JBCo and n.BillMonth = l.BillMonth and n.BillNumber = l.BillNumber
	update dbo.bJBID 
	set Purge = n.Purge, AuditYN = n.AuditYN 
	from inserted n 
	join dbo.bJBID d on n.JBCo = d.JBCo and n.BillMonth = d.BillMonth and n.BillNumber = d.BillNumber
	update dbo.bJBIJ 
	set Purge = n.Purge, AuditYN = n.AuditYN 	
	from inserted n 
	join dbo.bJBIJ j on n.JBCo = j.JBCo and n.BillMonth = j.BillMonth and n.BillNumber = j.BillNumber
	return
	END
    

declare bcInserted cursor local fast_forward for
select i.JBCo, i.BillMonth, i.BillNumber, i.InvStatus, i.CustGroup,
	i.Customer, i.Contract, i.ChgOrderAmt, i.BillGroup
from inserted i with (nolock)
order by i.JBCo, i.BillMonth, i.BillNumber
   
open bcInserted
select @openinsertcursor = 1
   
fetch next from bcInserted into @jbco, @billmth, @billnum, @invstatus, @invcustgroup, @invcustomer,
	@invcontract, @invchgorderamt, @billgroup
while @@fetch_status = 0
	begin	/* Begin inserted loop */
  	select @glco = c.GLCo, @prevupdateYN = b.PrevUpdateYN
  	from dbo.bJCCO c
	join dbo.bJBCO b on b.JBCo = c.JCCo
  	where c.JCCo = @jbco
  	select @lastmthsubclsd = LastMthSubClsd
  	from dbo.bGLCO
  	where GLCo = @glco
	if @billmth <= @lastmthsubclsd and @invstatus in ('A', 'D')
 		begin
		if @invstatus = 'A'
			begin
 			select @errmsg = 'Month is closed in subledgers. ' 
 			goto error
			end
		if @invstatus = 'D'
			begin
			exec @rcode = dbo.vspJBITCheckForRetgRel @jbco, @billmth, @billnum, @errmsg output
			if @rcode <> 0 
				begin
				select @errmsg = 'Month is closed in subledgers and ' + @errmsg
				goto error
				end
			end
 		end
   
   	if @prevupdateYN = 'Y' and (Update(ChgOrderAmt) and @invstatus <> 'D')
   		begin
   		exec @rcode = dbo.bspJBUpdatePrevChgOrderValues @jbco, @billmth, @billnum, @invcustgroup, @invcustomer,
   			@invcontract, @invchgorderamt, @billgroup, @errmsg output
   		if @rcode = 1 goto error
   		end
   IF EXISTS (
		SELECT 1 
		FROM inserted i 
			JOIN deleted d 
				ON i.KeyID = d.KeyID
				WHERE ISNULL(i.JBReviewerGroup,'') <> ISNULL(d.JBReviewerGroup,'')
		)
		BEGIN
			DELETE FROM dbo.vJBReviewers
			Where JBCo = @jbco
				And JBBillMth = @billmth
				And JBBillNmbr = @billnum
			insert into vJBReviewers 
				(
					  JBCo          
					 ,JBBillMth      
					 ,JBBillNmbr     
					 ,Reviewer       
					 ,ApprvdYN       
					 ,ApprovalSeq    
					 ,DateAssigned   
					 ,DateApproved   
					 ,AmountApproved 
					 ,Rejected       
					 ,RejReason           
					 ,RejectDate     
				)
			Select JBIN.JBCo, JBIN.BillMonth, JBIN.BillNumber,HQRD.Reviewer,[ApprvdYN]='N',HQRD.ApprovalSeq,[DateAssigned]= GETDATE(),
			[DateApproved]=null,[AmountApproved]=null,[Rejected]=null,[RejReason]='',[RejectDate] = null
			From dbo.bJBIN JBIN
			Join dbo.vHQRG HQRG On HQRG.ReviewerGroup = JBIN.JBReviewerGroup
			Join dbo.vHQRD HQRD On HQRD.ReviewerGroup = HQRG.ReviewerGroup
			Where JBIN.JBCo = @jbco
			And JBIN.BillMonth = @billmth
			And JBIN.BillNumber = @billnum
			AND EXISTS (SELECT 1 FROM dbo.bHQRV v WHERE HQRD.Reviewer =v.Reviewer AND v.Active = 'Y')
	END	
   	fetch next from bcInserted into @jbco, @billmth, @billnum, @invstatus, @invcustgroup, @invcustomer,
   		@invcontract, @invchgorderamt, @billgroup
	end	/* End inserted loop */
    
/*Issue 13667 (11/16/2001)*/
If exists(select * from inserted i join dbo.bJBCO c on i.JBCo = c.JBCo where (i.AuditYN = 'Y' and c.AuditBills = 'Y'))
    BEGIN
    If Update(Invoice)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Invoice', d.Invoice, i.Invoice, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.Invoice,'') <> isnull(i.Invoice,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    If Update(Contract)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Contract', d.Contract, i.Contract, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.Contract,'') <> isnull(i.Contract,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(CustGroup)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'CustGroup', convert(varchar(3), d.CustGroup), convert(varchar(3), i.CustGroup), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.CustGroup <> i.CustGroup
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(Customer)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Customer', convert(varchar(10), d.Customer), convert(varchar(10), i.Customer), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.Customer <> i.Customer
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(InvStatus)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvStatus', d.InvStatus, i.InvStatus, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.InvStatus <> i.InvStatus
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(Application)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Application', convert(varchar(5), d.Application), convert(varchar(5), i.Application), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.Application,-32768) <> isnull(i.Application,-32768)
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
   
    If Update(ProcessGroup)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ProcessGroup', d.ProcessGroup, i.ProcessGroup, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ProcessGroup,'') <> isnull(i.ProcessGroup,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(RestrictBillGroupYN)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'RestrictBillGroupYN', d.RestrictBillGroupYN, i.RestrictBillGroupYN, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.RestrictBillGroupYN <> i.RestrictBillGroupYN
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillGroup)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillGroup', d.BillGroup, i.BillGroup, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.BillGroup,'') <> isnull(i.BillGroup,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(RecType)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'RecType', convert(varchar(3), d.RecType), convert(varchar(3), i.RecType), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.RecType <> i.RecType
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(DueDate)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'DueDate', convert(varchar(8), d.DueDate,1), convert(varchar(8), i.DueDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.DueDate <> i.DueDate
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(InvDate)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvDate', convert(varchar(8), d.InvDate,1), convert(varchar(8), i.InvDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.InvDate <> i.InvDate
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PayTerms)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PayTerms', d.PayTerms, i.PayTerms, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.PayTerms,'') <> isnull(i.PayTerms,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(DiscDate)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'DiscDate', convert(varchar(8), d.DiscDate,1), convert(varchar(8), i.DiscDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.DiscDate,'') <> isnull(i.DiscDate,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(FromDate)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'FromDate', convert(varchar(8), d.FromDate,1), convert(varchar(8), i.FromDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.FromDate,'') <> isnull(i.FromDate,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(ToDate)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ToDate', convert(varchar(8), d.ToDate,1), convert(varchar(8), i.ToDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ToDate,'') <> isnull(i.ToDate,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillAddress)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillAddress', d.BillAddress, i.BillAddress, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.BillAddress,'') <> isnull(i.BillAddress,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillAddress2)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillAddress2', d.BillAddress2, i.BillAddress2, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.BillAddress2,'') <> isnull(i.BillAddress2,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillCity)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillCity', d.BillCity, i.BillCity, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.BillCity,'') <> isnull(i.BillCity,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillState)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillState', d.BillState, i.BillState, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.BillState,'') <> isnull(i.BillState,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillZip)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillZip', d.BillZip, i.BillZip, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.BillZip,'') <> isnull(i.BillZip,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    If Update(BillCountry)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillCountry', d.BillCountry, i.BillCountry, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.BillCountry,'') <> isnull(i.BillCountry,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    If Update(ARTrans)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ARTrans', convert(varchar(10), d.ARTrans), convert(varchar(10), i.ARTrans), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ARTrans,-2147483648) <> isnull(i.ARTrans,-2147483648)
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(InvTotal)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvTotal', convert(varchar(13), d.InvTotal), convert(varchar(13), i.InvTotal), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.InvTotal <> i.InvTotal
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(InvRetg)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvRetg', convert(varchar(13), d.InvRetg), convert(varchar(13), i.InvRetg), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.InvRetg <> i.InvRetg
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(RetgRel)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'RetgRel', convert(varchar(13), d.RetgRel), convert(varchar(13), i.RetgRel), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.RetgRel <> i.RetgRel
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(InvDisc)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvDisc', convert(varchar(13), d.InvDisc), convert(varchar(13), i.InvDisc), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.InvDisc <> i.InvDisc
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(TaxBasis)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'TaxBasis', convert(varchar(13), d.TaxBasis), convert(varchar(13), i.TaxBasis), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.TaxBasis <> i.TaxBasis
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(InvTax)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvTax', convert(varchar(13), d.InvTax), convert(varchar(13), i.InvTax), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.InvTax <> i.InvTax
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(InvDue)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvDue', convert(varchar(13), d.InvDue), convert(varchar(13), i.InvDue), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.InvDue <> i.InvDue
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevAmt)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevAmt', convert(varchar(13), d.PrevAmt), convert(varchar(13), i.PrevAmt), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevAmt <> i.PrevAmt
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevRetg)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevRetg', convert(varchar(13), d.PrevRetg), convert(varchar(13), i.PrevRetg), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevRetg <> i.PrevRetg
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevRRel)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevRRel', convert(varchar(13), d.PrevRRel), convert(varchar(13), i.PrevRRel), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevRRel <> i.PrevRRel
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevTax)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevTax', convert(varchar(13), d.PrevTax), convert(varchar(13), i.PrevTax), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevTax <> i.PrevTax
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevDue)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevDue', convert(varchar(13), d.PrevDue), convert(varchar(13), i.PrevDue), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevDue <> i.PrevDue
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(ARRelRetgTran)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ARRelRetgTran', convert(varchar(10), d.ARRelRetgTran), convert(varchar(10), i.ARRelRetgTran), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ARRelRetgTran,-2147483648) <> isnull(i.ARRelRetgTran,-2147483648)
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(ARRelRetgCrTran)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ARRelRetgCrTran', convert(varchar(10), d.ARRelRetgCrTran), convert(varchar(10), i.ARRelRetgCrTran), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ARRelRetgCrTran,-2147483648) <> isnull(i.ARRelRetgCrTran,-2147483648)
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(ARGLCo)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ARGLCo', convert(varchar(3), d.ARGLCo), convert(varchar(3), i.ARGLCo), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.ARGLCo <> i.ARGLCo
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(JCGLCo)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'JCGLCo', convert(varchar(3), d.JCGLCo), convert(varchar(3), i.JCGLCo), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.JCGLCo <> i.JCGLCo
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(CurrContract)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'CurrContract', convert(varchar(13), d.CurrContract), convert(varchar(13), i.CurrContract), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.CurrContract <> i.CurrContract
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevWC)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevWC', convert(varchar(13), d.PrevWC), convert(varchar(13), i.PrevWC), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevWC <> i.PrevWC
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(WC)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'WC', convert(varchar(13), d.WC), convert(varchar(13), i.WC), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.WC <> i.WC
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevSM)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevSM', convert(varchar(13), d.PrevSM), convert(varchar(13), i.PrevSM), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevSM <> i.PrevSM
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(Installed)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Installed', convert(varchar(13), d.Installed), convert(varchar(13), i.Installed), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.Installed <> i.Installed
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(Purchased)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Purchased', convert(varchar(13), d.Purchased), convert(varchar(13), i.Purchased), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.Purchased <> i.Purchased
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(SM)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'SM', convert(varchar(13), d.SM), convert(varchar(13), i.SM), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.SM <> i.SM
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(SMRetg)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'SMRetg', convert(varchar(13), d.SMRetg), convert(varchar(13), i.SMRetg), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.SMRetg <> i.SMRetg
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevSMRetg)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevSMRetg', convert(varchar(13), d.PrevSMRetg), convert(varchar(13), i.PrevSMRetg), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevSMRetg <> i.PrevSMRetg
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevWCRetg)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevWCRetg', convert(varchar(13), d.PrevWCRetg), convert(varchar(13), i.PrevWCRetg), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevWCRetg <> i.PrevWCRetg
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(WCRetg)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'WCRetg', convert(varchar(13), d.WCRetg), convert(varchar(13), i.WCRetg), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.WCRetg <> i.WCRetg
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevChgOrderAdds)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevChgOrderAdds', convert(varchar(13), d.PrevChgOrderAdds), convert(varchar(13), i.PrevChgOrderAdds), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevChgOrderAdds <> i.PrevChgOrderAdds
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevChgOrderDeds)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevChgOrderDeds', convert(varchar(13), d.PrevChgOrderDeds), convert(varchar(13), i.PrevChgOrderDeds), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevChgOrderDeds <> i.PrevChgOrderDeds
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(ChgOrderAmt)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ChgOrderAmt', convert(varchar(13), d.ChgOrderAmt), convert(varchar(13), i.ChgOrderAmt), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.ChgOrderAmt <> i.ChgOrderAmt
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillOnCompleteYN)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillOnCompleteYN', d.BillOnCompleteYN, i.BillOnCompleteYN, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.BillOnCompleteYN <> i.BillOnCompleteYN
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(BillType)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'BillType', d.BillType, i.BillType, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.BillType <> i.BillType
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(Template)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Template', d.Template, i.Template, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.Template,'') <> isnull(i.Template,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(CustomerReference)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'CustomerReference', d.CustomerReference, i.CustomerReference, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.CustomerReference,'') <> isnull(i.CustomerReference,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(CustomerJob)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'CustomerJob', d.CustomerJob, i.CustomerJob, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.CustomerJob,'') <> isnull(i.CustomerJob,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(ACOThruDate)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ACOThruDate', convert(varchar(8), d.ACOThruDate,1), convert(varchar(8), i.ACOThruDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ACOThruDate,'') <> isnull(i.ACOThruDate,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(OverrideGLRevAcctYN)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'OverrideGLRevAcctYN', d.OverrideGLRevAcctYN, i.OverrideGLRevAcctYN, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.OverrideGLRevAcctYN <> i.OverrideGLRevAcctYN
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(OverrideGLRevAcct)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'OverrideGLRevAcct', d.OverrideGLRevAcct, i.OverrideGLRevAcct, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.OverrideGLRevAcct,'') <> isnull(i.OverrideGLRevAcct,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    If Update(InvDescription)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'InvDescription', d.InvDescription, i.InvDescription, getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.InvDescription,'') <> isnull(i.InvDescription,'')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    If Update(RetgTax)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'RetgTax', convert(varchar(13), d.RetgTax), convert(varchar(13), i.RetgTax), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.RetgTax <> i.RetgTax
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevRetgTax)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevRetgTax', convert(varchar(13), d.PrevRetgTax), convert(varchar(13), i.PrevRetgTax), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevRetgTax <> i.PrevRetgTax
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    If Update(RetgTaxRel)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'RetgTaxRel', convert(varchar(13), d.RetgTaxRel), convert(varchar(13), i.RetgTaxRel), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.RetgTaxRel <> i.RetgTaxRel
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    
    If Update(PrevRetgTaxRel)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'PrevRetgTaxRel', convert(varchar(13), d.PrevRetgTaxRel), convert(varchar(13), i.PrevRetgTaxRel), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.PrevRetgTaxRel <> i.PrevRetgTaxRel
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
    If Update(Certified)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'Certified', convert(varchar(1), d.Certified), convert(varchar(1), i.Certified), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where d.Certified <> i.Certified
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		End
	If Update(CertifiedDate)
		begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'CertifiedDate', convert(varchar(8), d.CertifiedDate,1), convert(varchar(8), i.CertifiedDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.CertifiedDate, '') <> isnull(i.CertifiedDate, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		end
    If Update(ClaimDate)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ClaimDate', convert(varchar(8), d.ClaimDate,1), convert(varchar(8), i.ClaimDate,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ClaimDate, '') <> isnull(i.ClaimDate, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		END
    If Update(JBReviewerGroup)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'JBReviewerGroup', convert(varchar(8), d.JBReviewerGroup,1), convert(varchar(8), i.JBReviewerGroup,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.JBReviewerGroup, '') <> isnull(i.JBReviewerGroup, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		END
    If Update(ReadyforReview)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ReadyforReview', convert(varchar(8), d.ReadyforReview,1), convert(varchar(8), i.ReadyforReview,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ReadyforReview, '') <> isnull(i.ReadyforReview, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		END
     If Update(SenttoCustomer)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'SenttoCustomer', convert(varchar(8), d.SenttoCustomer,1), convert(varchar(8), i.SenttoCustomer,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.SenttoCustomer, '') <> isnull(i.SenttoCustomer, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		END
	If Update(ApprovedforBilling)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'ApprovedforBilling', convert(varchar(8), d.ApprovedforBilling,1), convert(varchar(8), i.ApprovedforBilling,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.ApprovedforBilling, '') <> isnull(i.ApprovedforBilling, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		END
	If Update(DraftApproved)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'DraftApproved', convert(varchar(8), d.DraftApproved,1), convert(varchar(8), i.DraftApproved,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.DraftApproved, '') <> isnull(i.DraftApproved, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		END
If Update(AssignedTo)
		Begin
		Insert dbo.bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
		Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'C', 'AssignedTo', convert(varchar(8), d.AssignedTo,1), convert(varchar(8), i.AssignedTo,1), getdate(), SUSER_SNAME()
		From inserted i
		Join deleted d on d.JBCo = i.JBCo and d.BillMonth = i.BillMonth and d.BillNumber = i.BillNumber
		Join dbo.bJBCO c on c.JBCo = i.JBCo
		Where isnull(d.AssignedTo, '') <> isnull(i.AssignedTo, '')
		and c.AuditBills = 'Y' and i.AuditYN = 'Y'
		END
      
    END
   
if @openinsertcursor = 1
	begin
	close bcInserted
	deallocate bcInserted
	select @openinsertcursor = 0
	end
    
return
error:
select @errmsg = @errmsg + ' - cannot update JB Bill Header!'
RAISERROR(@errmsg, 11, -1);
rollback transaction
if @openinsertcursor = 1
	begin
	close bcInserted
	deallocate bcInserted
	select @openinsertcursor = 0
	end


