
/****** Object:  Trigger dbo.btJBINi    Script Date: 8/28/99 9:37:37 AM ******/
   CREATE  trigger [dbo].[btJBINi] on [dbo].[bJBIN] for INSERT as

/*-----------------------------------------------------------------
* Created:  kb 2/25/99
* Modified: bc 06/01/00
*     kb 4/14/00 - check for isnumeric when update last invoice.  issue 9517
*     bc 04/19/00 - readded acothrudate
*     bc 05/10/00 - rewrote how the previous change order adds & deds are calculated
*     kb 5/22/00 - changed bBillGroup to be bBillingGroup
*       bc 09/19/00 - added lastmthsubclosed check
*     bc 09/27/00 - corrected the select on JBCX to join on the items just added to jbit
*     bc 11/07/00 - removed restriction in front of bspJBProgressBillItemsInit that only
*                     allowed bill types of 'P' to call said procedure
*     bc 11/29/00 - changed invoice update to JB and AR to have @autoseq in the first If .... Then
*                     because having @autoseq in the where clause didn't prevent an unwanted update to ARCO
*   allenn 06/06/01 - include code to add HQ Master Audit entry
*       bc 07/10/01 - issue #13974
*     allenn 07/26/01 - edited code to add HQ Master Audit entry issue #13667
*     kb 10/22/01 - issue #14971
*       ALLENN 11/16/2001 Issue #13667
*       kb 2/19/2 - issue #16147
*       dhv 8/21/02 - issue #18337 Changed JBCO and ARCO update statements for last invoice number
*   TJL 11/05/02 - Issue #19211, Allow Releasing Retainage on True T&M Bills with Contracts
*   TJL 06/27/03 - Issue #21628, Problem w/#19211 above, reverse 19211 mods
*   TJL 12/16/03 - Issue #21076, Remove old joins, remove psuedo cursors, mod PrevChgOrderAdd/Deds get
*   TJL 03/15/04 - Issue #24051, Correct Keystring, Converted BillMonth
*   TJL 03/15/04 - Issue #24031, Do Not Audit JBCO.LastInvoice, ARCO.InvLastNum from JBIN triggers
*   TJL 05/10/04 - Issue #24566, Correct incorrect (convert(varchar(), ____)) statements thru-out
*   TJL 07/30/04 - Issue #25260, Update ChgOrderAdds/Deds by BillGroup
*   TJL 08/27/04 - Issue #25434, Add isnull() relative to BillGroup
*   TJL 08/30/04 - Issue #25431, Accumulate Adds/Deds by Bill not by Item
*   TJL 09/20/04 - Issue #25399, Fix 25431 above. Accumulate Adds/Deds relative to 
*           the current Bills Items only. (Not by JBIN BillGroup only)
*   TJL 01/26/05 - Issue #26941, Related to #21076.  Fix PrevChgOrderAdds/PrevChgOrderDeds doubling in value
*   TJL 03/07/08 - Issue #127077, International Addresses
*   TJL 03/13/08 - Issue #127452, Trigger error (Invalid TaxCode) being reported incorrectly. 
*   GG 06/16/08 - #128324 - fix Country/State validation 
*   TJL 01/02/09 - Issue #120173, Combine Progress and T&M Auto-Initialization
*   CHS 12/16/2011 - B-08120 - Move bills to next month
*       JayR 11/18/2014 TFS-108415 A cursor was running tons of selects that were not needed causing it to be very slow.
*   GF 04/07/2015 TFS-139437 fix for previous change values not being retrieved, always zero.
*   ZT PER TJL 03/09/2019 - VSTS 141682, Modified to handle JB Progress Bill initialization for a single bill item.
*       ZT 06/14/2019 VSTS 148794
*   OD 09/08/2021 VSTS 349117 Set login Name to null initially instead of user name 
*   JV 02/13/2023 - VSTS 444828 - Adding defaulting vJBRecipients for JB Email
*   JayR 05/01/2024 VSTS 514457 Putting in more Bill Control options 
*   JayR 5/5/2025 - VSTS 498080 Switching to longer datatypes like bDollar2, bUnits2, bUnitCost2
*
*  This trigger rejects update in bJBIN (HR Company) if the
*  following error condition exists:
*
*   Invalid HQ Company number
*
*/----------------------------------------------------------------
declare @errmsg varchar(255), @numrows int, @validcnt int, @validcnt2 int

declare @jbco bCompany, @billmth bMonth, @billnum int, @billtype char(1), @arco bCompany,
    @invoice varchar(10),@invdate bDate, @invstatus char(1),
    @custgroup bGroup, @customer bCustomer, @contract bContract, 
    @itembillgroup bBillingGroup, @procgroup varchar(10),   
    @fromdate bDate, @todate bDate, @acothrudate bDate, 
    @payterms bPayTerms, @discdate bDate, @duedate bDate, @discrate bPct,
    @prevchgorderdeds bDollar2, @prevchgorderadds bDollar2,
    @rcode tinyint, @autoseq bYN, @invopt char(10), @limitopt char(1),@autoinit bYN,
  @glco bCompany, @lastmthsubclsd bMonth, @openinsertcursor int, @billgroup bBillingGroup,
    @prevbillmth bMonth, @prevbillnumber int, @prevaco bACO, @nullcnt int,  
    @billinitopt char(1), 
    @purgeyn bYN, @audityn bYN,@JBReviewersGroup VARCHAR(max), @msg varchar(255)

DECLARE @Reviewer VARCHAR(max), @ApprovalSeq TINYINT,@DateAssigned bDate,@loginName bVPUserName
select @numrows = @@rowcount, @rcode = 0, @openinsertcursor = 0;

if @numrows = 0 return

set nocount on
   
--validate JB Company
select @validcnt = count(*) 
from inserted i
join bHQCO h (nolock) on i.JBCo = h.HQCo
if @validcnt <> @numrows
  begin
  select @errmsg = 'Invalid JB Company'
  goto error
  end

--JB Company must be a valid JC Company
select @validcnt = count(*) 
from inserted i
join bJCCO c on i.JBCo =c.JCCo
if @validcnt <> @numrows
  begin
  select @errmsg = 'JB Company not setup in JC'
  goto error
  end

IF EXISTS (
	SELECT 1
	FROM inserted i
	  JOIN bJBCO JBCO on i.JBCo = JBCO.JBCo
	WHERE ISNULL(i.IsInterfacing,'') <> 'Y'  --If we are interfacing then this restrict does not apply
	AND CASE 
		WHEN ISNULL(JBCO.ClosedMthBillControl,'N') = 'N' THEN 'Y'
		WHEN JBCO.ClosedMth IS NULL THEN 'Y'
		WHEN JBCO.ClosedMth < i.BillMonth THEN 'Y'
		WHEN EXISTS (SELECT 1 FROM HQRoleMember m WHERE m.Role = JBCO.JBBillAdminRole AND m.UserName = ORIGINAL_LOGIN()) THEN 'Y'	
		ELSE 'N' END = 'N'
	)
	BEGIN
		SET @errmsg = 'Cannot create a bill in a closed month';
		GOTO error;
	END;
  
--validate Bill Country
select @validcnt = count(1)
from dbo.bHQCountry c (nolock) 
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
join dbo.bHQCO c (nolock) on c.HQCo = i.JBCo  -- join to get Default Country
join dbo.bHQST s (nolock) on isnull(i.BillCountry,c.DefaultCountry) = s.Country and i.BillState = s.State
select @nullcnt = count(1) from inserted where BillState is null
if @validcnt + @nullcnt <> @numrows
  begin
  select @errmsg = 'Invalid Bill Country and State combination'
  goto error
  end


/* Cycle through inserted which will add the items either initializing from JCCP if the AutoInitYN flag
  is turned on or initializing to zero if it is turned off.*/
declare bcInserted cursor local fast_forward for
select i.JBCo, i.BillMonth, i.BillNumber, Purge, AuditYN 
from inserted i with (nolock)
order by i.JBCo, i.BillMonth, i.BillNumber

open bcInserted
select @openinsertcursor = 1

fetch next from bcInserted into @jbco, @billmth, @billnum, @purgeyn, @audityn 
while @@fetch_status = 0
    begin /* Begin inserted loop */
    
    
    /* Bill Purge, Do NOT update Previous Amounts on Later bills */
  if @purgeyn = 'Y' and @audityn = 'Y'
        begin
        if @openinsertcursor = 1
          begin
          close bcInserted
          deallocate bcInserted
          select @openinsertcursor = 0
          end
        goto begin_audit
        end 
    
    
    
    select @glco = GLCo
    from bJCCO with (nolock)
    where JCCo = @jbco
    
      
    select @lastmthsubclsd = LastMthSubClsd
    from bGLCO with (nolock)
    where GLCo = @glco
    if @billmth <= @lastmthsubclsd
      begin
      select @errmsg = 'Month is closed in subledgers '
      goto error
      end

    /* Get info from inserted for this bill*/
    select @invoice = i.Invoice, @custgroup = i.CustGroup, @customer = i.Customer, @contract = i.Contract, 
      @itembillgroup = i.BillGroup, @invdate = i.InvDate, @limitopt = JBLimitOpt,
      @fromdate = i.FromDate, @todate = i.ToDate, @procgroup = i.ProcessGroup,
      @payterms = i.PayTerms, @acothrudate = i.ACOThruDate,
    @autoinit = i.AutoInitYN, @billtype = i.BillType, @billinitopt = InitOption
  from inserted i
  join bJCCM c with (nolock) on c.JCCo = i.JBCo and c.Contract = i.Contract
  where JBCo = @jbco and BillMonth = @billmth and BillNumber = @billnum 
   
    if @payterms is not null
      begin
      exec @rcode = bspHQPayTermsDateCalc @payterms, @invdate, @discdate output, @duedate output, @discrate output, @errmsg output
      if @rcode <> 0 goto error
      end

    IF @billtype in ('P','B') and @contract is not null --Only initialize JBIT and Prev ChangeOrder stuff if Contract exists.          
      BEGIN /* Begin BillType P or B */
      --if @billtype <> 'P' select @autoinit = 'N'

      exec @rcode = bspJBProgressBillItemsInit @jbco, @billmth, @contract, @itembillgroup, @invdate, @fromdate, 
          @todate, @procgroup, @billnum, @discrate, @acothrudate, @autoinit, @billinitopt, null, @errmsg output
      if @rcode <> 0 goto error
 
      /* Begin PrevChgOrderAdds/Deds Update Process */
        SELECT @prevchgorderadds = 0
         , @prevchgorderdeds = 0;
   
      /* Update PrevChgOrderAdds and PrevChgOrderDeds for this new Bill.  Total up 
         Change Order values from earlier Bills relative to the Items on this 
         new Bill. */
      
      SELECT @prevchgorderadds = SUM(CASE WHEN Sum_ChgOrderAmt > 0 THEN Sum_ChgOrderAmt ELSE 0 END)
          , @prevchgorderdeds = SUM(CASE WHEN Sum_ChgOrderAmt < 0 THEN Sum_ChgOrderAmt ELSE 0 END)
      FROM (
        SELECT ISNULL(SUM(ChgOrderAmt),0) AS Sum_ChgOrderAmt
            , x.ACO
            , x.BillMonth
            , x.BillNumber
        FROM bJBCX x with (nolock)  
            JOIN  bJCOI i with (nolock) on i.JCCo = x.JBCo and i.Job = x.Job and i.ACO = x.ACO and i.ACOItem = x.ACOItem
              -- join JBIT for current bill (NOT prev bills) to accumulate totals relative to only those Items on this bill.  
            JOIN bJBIT t with (nolock) on t.JBCo = @jbco and t.BillMonth = @billmth and t.BillNumber = @billnum and t.Item = i.Item
          JOIN (
            SELECT BillMonth AS PrevBillMonth
                , BillNumber AS PrevBillNumber
              FROM bJBIN with (nolock)
              WHERE JBCo = @jbco and Contract = @contract 
        and ((BillMonth < @billmth) or (BillMonth = @billmth and BillNumber < @billnum))
        and InvStatus <> 'D'
            ) PrevJBIN
            ON x.BillMonth = PrevJBIN.PrevBillMonth
            AND x.BillNumber = PrevJBIN.PrevBillNumber
          WHERE x.JBCo = @jbco 
        and x.ACO IN 
          (
          SELECT ACO 
          FROM bJBCC with (nolock) 
          WHERE JBCo = @jbco   -- This join is not unique so that is why this is in a "in" instead of inside the join.
          and BillMonth = PrevJBIN.PrevBillMonth
          and BillNumber = PrevJBIN.PrevBillNumber
          )
        GROUP BY x.ACO, x.BillMonth, x.BillNumber
        ) xx;
      
      -- Note: The "where" clause is contructed to only update if needed because of huge triggers on the bJBIN table.
      UPDATE dbo.bJBIN 
        SET PrevChgOrderAdds = ISNULL(@prevchgorderadds,0)
        , PrevChgOrderDeds = ISNULL(@prevchgorderdeds,0)
        , AuditYN = 'N'
      FROM inserted i
          JOIN bJBIN j on i.JBCo = j.JBCo and i.BillMonth = j.BillMonth and i.BillNumber = j.BillNumber
      WHERE i.JBCo = @jbco 
      AND i.BillMonth = @billmth 
      AND i.BillNumber = @billnum
        AND (i.PrevChgOrderAdds <> ISNULL(@prevchgorderadds,0) OR i.PrevChgOrderDeds <> ISNULL(@prevchgorderdeds,0))  --NOTE: Try to only update if needed
      
      -- Note: The "where" clause is contructed to only update if needed because of huge triggers on the bJBIN table.
      UPDATE dbo.bJBIN 
        SET AuditYN = 'Y'
            FROM inserted i
        JOIN bJBIN j on i.JBCo = j.JBCo and i.BillMonth = j.BillMonth and i.BillNumber = j.BillNumber
      WHERE i.JBCo = @jbco 
      AND i.BillMonth = @billmth 
      AND i.BillNumber = @billnum
      AND ISNULL(i.AuditYN,'') <> 'Y'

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
         ,LoginName      
         ,RejectDate     
      )
      Select JBIN.JBCo, JBIN.BillMonth, JBIN.BillNumber,HQRD.Reviewer,[ApprvdYN]='N',HQRD.ApprovalSeq,[DateAssigned]= GETDATE(),
      [DateApproved]=null,[AmountApproved]=null,[Rejected]=null,[RejReason]='',[LoginName]=null,[RejectDate] = null
      From dbo.bJBIN JBIN
      Join dbo.vHQRG HQRG On HQRG.ReviewerGroup = JBIN.JBReviewerGroup
      Join dbo.vHQRD HQRD On HQRD.ReviewerGroup = HQRG.ReviewerGroup
      Where JBIN.JBCo = @jbco
      And JBIN.BillMonth = @billmth
      And JBIN.BillNumber = @billnum    
      AND EXISTS (SELECT 1 FROM dbo.bHQRV v WHERE HQRD.Reviewer =v.Reviewer AND v.Active = 'Y')
        END   /* End BillType P or B */
   
   --   /* read JBCO info */
   --   select @invopt = b.InvoiceOpt, @autoseq = b.AutoSeqInvYN, @arco = c.ARCo
   --   from bJBCO b
   --   join bJCCO c on c.JCCo = b.JBCo
   --   where b.JBCo = @jbco
   
   --   /* update JBCO with new invoice */
   -- /*   Rem'd per Issue 24031:  Redundant code!  This update has already taken place when 
   --    bspJBGetLastInvoice ran which created the automatic Invoice input on the form to begin with.
   --     In addition to creating bill manually, I also verified that Automatically initializing
   --    bills using both Progress Bill Init and T&M Init will also generate Invoice numbers correctly
   --    without the following code.  I will leave it here in case something has been overlooked. */
   --   if @autoseq = 'Y' and isnumeric(@invoice) = 1 and @invopt='J' 
   --     begin
   --     update bJBCO
   --     set LastInvoice = str(@invoice,10), AuditYN = 'N'
   --     where JBCo = @jbco and @invoice > LastInvoice
   -- 
   --     update bJBCO
   --     set AuditYN = 'Y'
   --     where JBCo = @jbco
   --     end
   -- 
   --   /* update ARCO with new invoice */
   --   if @autoseq = 'Y' and isnumeric(@invoice)= 1 and @invopt='A'
   --     begin 
   --     update bARCO
   --     set InvLastNum = str(@invoice,10), AuditYN = 'N'
   --     where ARCo = @arco and @invoice > InvLastNum
   -- 
   --     update bARCO
   --     set AuditYN = 'Y'
   --     where ARCo = @arco
   --     end

   /*Default Recipients for Statement Delivery*/
   if exists(select 1 from JCStatementDeliveryRecipients where JCCo = @jbco and Contract = @contract)
  BEGIN 


      insert into vJBRecipients (
                    [JBCo], 
                    [BillMonth], 
                    [BillNumber],
                    [Seq],
                    [RecipientName],
                    [RecipientEmail],
                    [RecipientAddress1],
                    [RecipientAddress2],
                    [RecipientCity],
                    [RecipientState],
                    [RecipientCountry],
                    [RecipientPostalCode],
                    [DeliveryMethod]) 
      select
      [JCCo],
      @billmth,
      @billnum,
      [Seq],
      [RecipientName],
      [RecipientEmail],
      [RecipientAddress1],
      [RecipientAddress2],
      [RecipientCity],
      [RecipientState],
      [RecipientCountry],
      [RecipientPostalCode],
      [DeliveryMethod] 
  
      from JCStatementDeliveryRecipients where JCCo = @jbco and Contract = @contract
  END
   
      fetch next from bcInserted into @jbco, @billmth, @billnum, @purgeyn, @audityn
   
        end   /* End Inserted Loop */
        
        
begin_audit:        
   
   /*Issue 13667 (11/16/2001)*/
   Insert bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
   Select 'bJBIN', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber),i.JBCo, 'A', null, null, null, getdate(), SUSER_SNAME()
   From inserted i
   Join bJBCO c with (nolock) on c.JBCo = i.JBCo
   Where c.AuditBills = 'Y' and i.AuditYN = 'Y'
   
   if @openinsertcursor = 1
    begin
    close bcInserted
    deallocate bcInserted
    select @openinsertcursor = 0
    end
   
   return
   
   error:
    select @errmsg = @errmsg + ' - cannot insert JB Progress Bill Header (JBIN)!'
    RAISERROR(@errmsg, 11, -1);
    rollback transaction
    if @openinsertcursor = 1
      begin
      close bcInserted
      deallocate bcInserted
      select @openinsertcursor = 0
      end
   
   
  

