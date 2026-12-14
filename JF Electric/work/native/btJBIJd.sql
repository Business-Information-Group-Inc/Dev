   
CREATE  TRIGGER [dbo].[btJBIJd] ON [dbo].[bJBIJ]
FOR DELETE AS

/**********************************************************************************
*  Created by: kb 5/15/00
*  Modified by: ALLENN 11/16/2001 Issue #13667
* 		kb 2/19/2 - issue #16147
*  		kb 2/2/2 - issue #18143  - to not update JCCD billstatus if purging
*		TJL 11/06/02 - Issue #18740, No need to update JBID when bill is purged
*		TJL 02/11/03 - Issue #20298, Don't remove Billed Status info if BillStatus = 2
*		TJL 09/08/03 - Issue #22126, Speed enhancement, remove psuedo cursor
*		TJL 03/15/04 - Issue #24051, Correct Keystring, Converted BillMonth
*		TJL 05/10/04 - Issue #24566, Correct incorrect (convert(varchar(), ____)) statements thru-out
*		TJL 05/14/04 - Issue #22526, Accurately accumulate JBID UM, Units, UnitPrice, ECM.  Phase #1
*		TJL 06/24/04 - Issue #24915, Increase Accuracy of JBID.SubTotal
*		TJL 12/14/04 - Issue #26526, Treat EM Equip transactions as Hourly based when RevCode is NULL
*		TJL 09/14/06 - Issue #122403, Show UM, Units, UnitPrice, ECM for NULL Material when SummaryOpt = 1 (Full Detail)
*		TJL 10/09/06 - Issue #122360, Related to Issue #26526 above.  Needed further adjustments.
*
*	This trigger rejects delete of bJBIJ
*	if the following error condition exists:
*		none
*
*
************************************************************************************/
declare @errmsg varchar(255), @validcnt int, @numrows int,
   	@billmth bMonth, @jbidseq int, @jbum bUM, @hours bHrs, @units bUnits,
   	@co bCompany, @mth bMonth, @billnum int, @line int, @jctrans bTrans,
   	@billstatus tinyint, @purgeyn bYN, @JBIJaudityn bYN, @openbJBIJcursor int,
    @markupopt char(1), @jbidum bUM, @priceopt char(1),
   	@jccdmatlgroup bGroup, @jccdmaterial bMatl, @jccdinco bCompany, @jccdloc bLoc,
   	@jccdcosttype bJCCType, @jccdphasegrp bGroup, @ctcategory char(1), 
   	@jctranstype char(2), @updateUPflag bYN, @updateUPtype char(1),
   	@conversion bUnitCost, @jbidunits bUnits, @jbidhrs bHrs, @jbidsubtotal numeric(15,5),
   	@jbidecm bECM, @emrcbasis char(1), @emgroup bGroup, @emrevcode bRevCode,
   	@delunitsYN bYN, @delhrsYN bYN, @calcUPflag char(1), @jbijcount int,
   	@Hbasiscount int, @Ubasiscount int, @ecmfactor smallint, @seqsumopt tinyint
   
   -- @seq int, @amt bDollar,
   
select @numrows = @@rowcount, @openbJBIJcursor = 0

if @numrows = 0 return
set nocount on

declare bJBIJ_delete cursor local fast_forward for
select d.JBCo, d.BillMonth, d.BillNumber, d.Line, d.Seq, d.JCMonth, d.JCTrans,
d.BillStatus, d.UM, d.Hours, d.Units, d.AuditYN, d.Purge,
c.MatlGroup, c.Material, c.INCo, c.Loc, c.CostType, c.PhaseGroup, 
c.JCTransType, d.EMGroup, d.EMRevCode
from deleted d
join bJCCD c with (nolock) on c.JCCo = d.JBCo and c.Mth = d.JCMonth and c.CostTrans = d.JCTrans

open bJBIJ_delete
select @openbJBIJcursor = 1
   
fetch next from bJBIJ_delete into @co, @billmth, @billnum, @line, @jbidseq, @mth, @jctrans,
	@billstatus, @jbum, @hours, @units, @JBIJaudityn, @purgeyn,	
   	@jccdmatlgroup, @jccdmaterial, @jccdinco, @jccdloc, @jccdcosttype, @jccdphasegrp,
   	@jctranstype, @emgroup, @emrevcode
while @@fetch_status = 0
   	begin
   	select @updateUPtype = 'Z', @updateUPflag = 'Y',		-- reset flags
   		@emrcbasis = null, @jbijcount = 0, @Hbasiscount = 0, @Ubasiscount = 0
   
   	/* If purge flag is set to 'Y',three conditions may exist.
   		1) If this is a single Bill being deleted by hitting 'Delete' Key
   		   then exit immediately to skip all unnecessary updates to detail
   		   records that are also being deleted.
   		2) If this is a True Purge then multiple Bills may exist in the 
   		   'delete' queue.  Again, it is OK to exit immediately since the
   		   'delete' queue will contain ONLY Bills (Detail Tables will contain
   		   ONLY records) marked for PURGE.  Therefore there is no sense in
   		   cycling through each Bill because they are ALL marked to be Purged.
   		3) Bill Lines or Detail sequences are being resequenced.  Since all values
   		   have already been established in all related tables, there is no need
   		   to perform trigger updates.
   
   		****NOTE**** 
   		JB is unique in that a user is allowed to delete a bill and its detail
   		from a JB Bill Header form.  There is potential for leaving detail out
   		there if a JBIN record is removed ADHOC but user insist on this capability. */
   
   	/* At this point, the combination of the Purge Flag and Audit Flag
   	   can be used to determine if this is a standard Purge (JCCD Bill
   	   Status NOT changed so exit immediately) or this is a form Delete 
   	   (JCCD BillStatus changed so process each JCTrans). */
   	if @purgeyn = 'Y' and @JBIJaudityn = 'N' 		-- True Purge or Resequence
   		begin
   		if @openbJBIJcursor = 1
   			begin
   			close bJBIJ_delete
   			deallocate bJBIJ_delete
   			select @openbJBIJcursor = 0
   			end
   		return
   		end
   
   	if @purgeyn = 'Y' and @JBIJaudityn = 'Y'	-- Single Bill Delete
   		begin
       	update bJCCD 
   		set JBBillStatus = 0, JBBillNumber = null, JBBillMonth = null
		from bJCCD 
   		where JCCo = @co and Mth = @mth and CostTrans = @jctrans
   		end
   	else
   		begin	--@purgeyn = N, Normal Individual JCTrans Delete processing
   
   		/* Obtain some values to use for further updates to other tables. */
   		select @jbijcount = count(*)
   		from bJBIJ with (nolock)
   		where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
   			and Line = @line and Seq = @jbidseq 
   			and (JCMonth <> @mth or (JCMonth = @mth and JCTrans <> @jctrans))
   
   		select @jbidum = d.UM, @jbidunits = d.Units, @jbidhrs = d.Hours, @jbidsubtotal = SubTotal,
   			@jbidecm = isnull(ECM, 'E')
   		from bJBID d with (nolock)			
   		where d.JBCo = @co and d.BillMonth = @billmth and d.BillNumber = @billnum
   			and d.Line = @line and d.Seq = @jbidseq 
   
   		select @ecmfactor = case isnull(@jbidecm, 1)
   						when 'E' then 1
   						when 'C' then 100
   						when 'M' then 1000 end
   		
   		select @seqsumopt = l.TemplateSeqSumOpt,  @markupopt = l.MarkupOpt, @priceopt = s.PriceOpt
   		from bJBIL l with (nolock)
   		join bJBTS s with (nolock) on s.JBCo = l.JBCo and s.Template = l.Template and s.Seq = l.TemplateSeq
   		where l.JBCo = @co and l.BillMonth = @billmth and l.BillNumber = @billnum
   		  	and l.Line = @line

   		select @ctcategory = JBCostTypeCategory 
   		from bJCCT with (nolock)
   		where PhaseGroup = @jccdphasegrp and CostType = @jccdcosttype
   		if @ctcategory is not null
   			begin
   			if (@jctranstype = 'PR' and @ctcategory = 'E') 
   				or (@jctranstype = 'MS' and @ctcategory = 'E') select @jctranstype = 'EM'
   			end
   
   		if @emgroup is not null and @emrevcode is not null
   			begin
   			/* Get Basis for this Equipment transaction */
   			select @emrcbasis = Basis
   			from bEMRC with (nolock)
   			where EMGroup = @emgroup and RevCode = @emrevcode
   			end	
   	
   	/************************************** Update Evaluation Section **************************************/
   		/* Begin evaluation of How (UpdateUPType) we will be updating Units, Hours,
   		   and UnitPrice. It is different depending upon the type of transaction
   		   (JCTransType) that is being processed. 
   		
   			M) Material may need to be converted before updating to JBID for accuracy
   			L) Labor, currently no special conversion required.  Separated just in case. 
   			E) Equipment, requires more research and customer input to determine how to
   			   summarize this accurately.  Separated for future developement 
   			Z) All others.  Update as they have always done unless special request from users. */

   		if @jccdmaterial is null and @jctranstype in ('AP', /*'PO',*/ 'IN', 'MI', 'MS', 'MO', 'MT')
   			and @ctcategory = 'M'
   			begin	/* Begin NULL JCCD Material Type evaluation */
			if @seqsumopt = 1
				begin	
				select @updateUPtype = 'M'
				goto BeginUpdate
				end
			else
				begin
				select @updateUPflag = 'N'
				goto BeginUpdate
				end
			End		/* End NULL JCCD Material Type evaluation */

   		if @jccdmaterial is not null and @jctranstype in ('AP', /*'PO',*/ 'IN', 'MI', 'MS', 'MO', 'MT')
   			and @ctcategory = 'M'
   			begin	/* Begin Material Type evaluation */
   			select @updateUPtype = 'M'
   
   			if @jbidum is null
   				begin
   				select @updateUPflag = 'N'
   				goto BeginUpdate	
   				end
   			else
   				begin	/* Begin @jbidum Not NULL */
   				if @jbum = @jbidum 	
   					begin
   					/* UMs are both the same and @jbidum is not null. */
   					select @updateUPflag = 'Y', @conversion = 1
   					goto BeginUpdate
   					end
   				else
   					begin	/* Begin UMs Different evaluation */
   					/* UMs are different and @jbidum is not null. */
   					If @priceopt = 'C'
   						begin
   						/* Can't really occur.  @jbidum would already be NULL, in 
   						   this case, having been set that way by bspJBTandMUpdateJBIDUnitPrice */
   						select @updateUPflag = 'N'
   						goto BeginUpdate	
   						end
   			
   					if @priceopt = 'P'
   						begin	
   						/* Get Converted UM conversion value.  It must exist otherwise @jbidum
   						   would already be set to NULL by bspJBTandMUpdateJBIDUnitPrice and we
   						   would not have gotten this far. */
   						select @conversion = u.Conversion
   						from bHQMU u with (nolock)
   						where u.MatlGroup = @jccdmatlgroup and u.Material = @jccdmaterial and u.UM = @jbum
   						if @conversion is null
   							begin
   							select @updateUPflag = 'N'
   							goto BeginUpdate	
   							end
   						else
   							begin
   							select @updateUPflag = 'Y'	-- @conversion retrieved above
   							goto BeginUpdate
   							end
   						end
   			
   					if @priceopt = 'L'
   						begin
   						/* Get Converted UM conversion value.  It must exist otherwise @jbidum
   						   would already be set to NULL by bspJBTandMUpdateJBIDUnitPrice and we
   						   would not have gotten this far. */
   						select @conversion = u.Conversion
   						from bINMU u with (nolock)
   						where u.MatlGroup = @jccdmatlgroup and u.Material = @jccdmaterial and u.UM = @jbum
   							and u.INCo = @jccdinco and u.Loc = @jccdloc
   						if @conversion is null
   							begin
   							select @conversion = u.Conversion
   							from bHQMU u with (nolock)
   							where u.MatlGroup = @jccdmatlgroup and u.Material = @jccdmaterial and u.UM = @jbum
   							if @conversion is null
   								begin
   								select @updateUPflag = 'N'
   								goto BeginUpdate	
   								end
   							else
   								begin
   								select @updateUPflag = 'Y'	-- @conversion retrieved above
   								goto BeginUpdate
   								end
   							end
   						end
   					end		/* End UMs Different evaluation */
   				end		/* End @jbidum Not NULL */
   			end		/* End Material Type evaluation */
   	
   		if @jctranstype in ('PR') and @ctcategory = 'L'
   			begin	/* Begin Labor HRS evaluation */
   			select @updateUPtype = 'L'
   			select @updateUPflag = 'Y'	
   			goto BeginUpdate	
   			end		/* End Labor HRS evaluation */
   		
   		if @jctranstype in ('EM',/* 'MS', 'PR',*/ 'JC') and @ctcategory = 'E'	--<-- Most Always will be 'EM' 'E'
   			begin	/* Begin Equipment evaluation */
   			select @updateUPtype = 'E'
   	
   			/* Equipment usage can be Hourly based or Unit based.  In each case below, JBID
   			   has already been preset (by procedure bspJBTandMUpdateJBIDUnitPrice) based upon 
   			   compatibility with this transaction.  Therefore at this point, we already
   			   know (by the condition of JBID), what the basis for this transaction is.  We 
   			   simply need to set update flags accordingly so that the update statement knows
   			   how to update. */
   	
   			/* #1 */
   			if @jbidunits = 0 and @jbidhrs = 0
   				begin	/* Begin JBID is Basis is unknown */
   				/* If JBID Units and Hours are both 0 then either JBID has been set by a transaction that 
   				   was based differently than others before it or, by bad luck and chance, the first two
   			 	   transactions to be processed canceled each other out.  In all cases, we really do not yet know
   				   if we are dealing with UnitBased or Hourly based!  JBIJ insert triggers will now need to
   				   evaluate the basis of this transaction compared to those already in JBIJ and 
   				   either update, if all are the same Basis, or not if the Basis's differ in anyway. */
 				select @Hbasiscount = Count(*)
 				from bJBIJ j with (nolock)
 				left join bEMRC e with (nolock) on e.EMGroup = j.EMGroup and e.RevCode = j.EMRevCode
 				where j.JBCo = @co and j.BillMonth = @billmth and j.BillNumber = @billnum
 					and j.Line = @line and j.Seq = @jbidseq and (e.Basis = 'H' or j.EMRevCode is null)
 					and (j.JCMonth <> @mth or (j.JCMonth = @mth and j.JCTrans <> @jctrans))
   		
   				select @Ubasiscount = Count(*)
   				from bJBIJ j with (nolock)
   				join bEMRC e with (nolock) on e.EMGroup = j.EMGroup and e.RevCode = j.EMRevCode
   				where j.JBCo = @co and j.BillMonth = @billmth and j.BillNumber = @billnum
   					and j.Line = @line and j.Seq = @jbidseq and e.Basis = 'U' and j.UM = @jbum 
   					and (j.JCMonth <> @mth or (j.JCMonth = @mth and j.JCTrans <> @jctrans))
   
   				if @emrcbasis = 'H' or @emrcbasis is null	--A Null EM RevCode is Hourly based
   					begin
   					if (@Hbasiscount = @jbijcount) and @jbidsubtotal = 0 
   						begin
   						/* Offseting values:  All existing records are Hourly based.  Update Hourly Yes */
   						select @updateUPflag = 'Y', @delunitsYN = 'N', @delhrsYN = 'Y', @calcUPflag = 'H'
   						goto BeginUpdate
   						end
   					else	
   						begin
   						/* This seq contains a mixed bag. Update No, leaving values at 0.00/null */
   						select @updateUPflag = 'N'
   						goto BeginUpdate
   						end
   					end
   
   				if @emrcbasis = 'U'
   					begin
   					/* Unfortunately (Unlike Hourly Based), there is no way to know the difference
   					   between whether JBID Units/Hrs are currently 0 because they were purposely
   					   set that way due to Mixed UM (or Mixed Hourly/Unit based) or if so because
   					   of the very unlikely possibility that transactions have been deleted in such
   					   a way leaving the exact combination of transactions that exactly cancel each
   					   other out.  Therefore we will play the odds and once 0, they will remain that
   					   way. */
   					select @updateUPflag = 'N'
   					goto BeginUpdate
   					end
   				end		/* End JBID is Basis is unknown */
   		
   			/* #2 */
   			if @jbidunits <> 0 and @jbidhrs = 0
   				begin	/* Begin JBID is UnitsBased */
   				select @updateUPflag = 'Y', @delunitsYN = 'Y', @delhrsYN = 'N', @calcUPflag = 'U' 
   				goto BeginUpdate		
   				end 	/* End JBID is UnitsBased */
   		
   			/* #3 */
   			if @jbidhrs <> 0 and @jbidunits = 0
   				begin	/* Begin JBID is Hours Based */
   				select @updateUPflag = 'Y', @delunitsYN = 'N', @delhrsYN = 'Y', @calcUPflag = 'H'
   				goto BeginUpdate
   				end  	/* End JBID is Hours Based */	
   		
   			/* #4 */
   			if @jbidhrs <> 0 and @jbidunits <> 0
   				begin	/* Begin JBID is TimeUnits Hours Based */
   				select @updateUPflag = 'Y', @delunitsYN = 'Y', @delhrsYN = 'Y', @calcUPflag = 'U'
   				goto BeginUpdate	
   				end		/* End JBID is TimeUnits Hours Based */
   	
   			end		/* End Equipment evaluation */
   
   /************************************** UPDATE SECTION **************************************************/	
   	BeginUpdate:
	
		update vJCFT
		Set Status = 'A', JBBillMonth = null, JBBillNumber = null
		from vJCFT
		inner join bJCCD on bJCCD.JCFTKeyID = vJCFT.KeyID
   		where bJCCD.JCCo = @co and bJCCD.Mth = @mth and bJCCD.CostTrans = @jctrans
   
       	update bJCCD 
   		set JBBillStatus = 0, JBBillNumber = null, JBBillMonth = null
		from bJCCD 
   		where JCCo = @co and Mth = @mth and CostTrans = @jctrans
   		--	and JBBillStatus <> 2	-- To always show transactions in JBTMJCDetail Form, Un-Rem here.
   									--	(Also see btJBIJu)
   	
   		/* The Update statement appears complex and needs to be. Break it down to individual
   		   operations when evaluating it.  The isnull() function is in place because there are 
   		   times when the Update for a particular field is to be ignored or left alone.  In
   		   these instances, the isnull() function will simply put back in what already exists. */
		update bJBID 
   		set Hours = isnull((case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then j.Hours - d.Hours			-- Not Necessary, left for consistency
   					when 'L' then j.Hours - d.Hours
   					when 'E' then case @delhrsYN when 'Y' then j.Hours - d.Hours end	
   					else j.Hours - d.Hours end				-- Should be 0 - 0
   				end),j.Hours),
   	  		Units = isnull((case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then j.Units - (d.Units * isnull(@conversion,1))
   					when 'L' then j.Units - d.Units			-- Not Necessary, left for consistency
   					when 'E' then case @delunitsYN when 'Y' then j.Units - d.Units end
   					else j.Units - d.Units end				-- Should be 0 - 0
   				end),j.Units),
   			UnitPrice = isnull((case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then case when (j.Units - (d.Units * isnull(@conversion,1))) = 0 then 0
   							else ((j.SubTotal - d.Amt)/(j.Units - (d.Units * isnull(@conversion,1)))) * @ecmfactor end
   					when 'L' then case when (j.Hours - d.Hours) = 0 then 0 
   							else (j.SubTotal - d.Amt)/(j.Hours - d.Hours) end
   					when 'E' then case isnull(@emrcbasis,'')
   						when 'U' then case @calcUPflag 
   							when 'U' then case when (j.Units - d.Units) = 0 then 0 
   								else ((j.SubTotal - d.Amt)/(j.Units - d.Units)) * @ecmfactor end end	-- @ecmfactor always 1 here
   						when 'H' then case @calcUPflag
   							when 'H' then case when (j.Hours - d.Hours) = 0 then 0 
   								else (j.SubTotal - d.Amt)/(j.Hours - d.Hours) end
   							when 'U' then case when (j.Units - d.Units) = 0 then 0 
   								else ((j.SubTotal - d.Amt)/(j.Units - d.Units)) * @ecmfactor end end	-- @ecmfactor always 1 here
   						when '' then case @calcUPflag
   							when 'H' then case when (j.Hours - d.Hours) = 0 then 0 
   								else (j.SubTotal - d.Amt)/(j.Hours - d.Hours) end end
   						end									
   					else d.UnitPrice end					-- Should be 0
   				end),j.UnitPrice), 
        		SubTotal = j.SubTotal - d.Amt,
   	  		MarkupTotal = isnull((case @markupopt when 'U' then 
   							case @updateUPflag when 'Y' then case @updateUPtype
   						when 'M' then (j.MarkupRate * (j.Units - (d.Units * isnull(@conversion,1)))) + j.MarkupAddl
   						when 'E' then case @delunitsYN when 'Y' then (j.MarkupRate * (j.Units - d.Units)) + j.MarkupAddl end
   						else (j.MarkupRate * (j.Units - d.Units)) + j.MarkupAddl end
   					end
   				else (j.MarkupRate * (j.SubTotal - d.Amt)) + j.MarkupAddl end),j.MarkupTotal),
   	  		Total = isnull(((j.SubTotal - d.Amt) + case @markupopt when 'U' then 
   							case @updateUPflag when 'Y' then case @updateUPtype
   						when 'M' then ((j.MarkupRate * (j.Units - (d.Units * isnull(@conversion,1)))) + j.MarkupAddl)
   						when 'E' then case @delunitsYN when 'Y' then ((j.MarkupRate * (j.Units - d.Units)) + j.MarkupAddl) end
   						else ((j.MarkupRate * (j.Units - d.Units)) + j.MarkupAddl) end
   					end
   				else ((j.MarkupRate * (j.SubTotal - d.Amt)) + j.MarkupAddl) end),j.Total),
   			AuditYN = 'N',
   			JCMonth = null, JCTrans = null
       	from bJBID j 
   		join deleted d on j.JBCo = d.JBCo and j.BillMonth = d.BillMonth 
   			and j.BillNumber = d.BillNumber and j.Line = d.Line and j.Seq = d.Seq 
   		where j.JBCo = @co and j.BillMonth = @billmth and j.BillNumber = @billnum
       		and j.Line = @line and j.Seq = @jbidseq and d.JCMonth = @mth 
   			and d.JCTrans = @jctrans and d.BillStatus = 1

		update bJBID 
		set AuditYN = 'Y'
		from bJBID j 
		join deleted d on j.JBCo = d.JBCo and j.BillMonth = d.BillMonth 
			and j.BillNumber = d.BillNumber and j.Line = d.Line and j.Seq = d.Seq 
		where j.JBCo = @co and j.BillMonth = @billmth and j.BillNumber = @billnum
			and j.Line = @line and j.Seq = @jbidseq and d.JCMonth = @mth 
			and d.JCTrans = @jctrans and d.BillStatus = 1
		end

	fetch next from bJBIJ_delete into @co, @billmth, @billnum, @line, @jbidseq, @mth, @jctrans,
		@billstatus, @jbum, @hours, @units, @JBIJaudityn, @purgeyn,	
		@jccdmatlgroup, @jccdmaterial, @jccdinco, @jccdloc, @jccdcosttype, @jccdphasegrp,
		@jctranstype, @emgroup, @emrevcode
   	end
   
if @openbJBIJcursor = 1
   	begin
   	close bJBIJ_delete
   	deallocate bJBIJ_delete
   	select @openbJBIJcursor = 0
   	end
   --------------------------------  REM'D FOR ISSUE #22126 ----------------------------------------------
   /*
   select @co = min(JBCo) 
   from deleted d
   while @co is not null
   	begin
   	select @billmth = min(BillMonth) 
   	from deleted d 
   	where JBCo = @co
    	while @billmth is not null
       	begin
        	select @billnum = min(BillNumber) 
   		from deleted d 
   		where JBCo = @co and BillMonth = @billmth
          	while @billnum is not null
           	begin
            	select @mth = min(JCMonth) 
   			from deleted d 
   
   			where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
            	while @mth is not null
               	begin
                   select @jctrans = min(JCTrans) 
   				from deleted d 
   				where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum 
   					and JCMonth = @mth
                   while @jctrans is not null
                   	begin
                     	select @line = Line, @jbidseq = Seq, @purgeyn = Purge,
   						@JBIJaudityn = AuditYN
   					from deleted d 
   					where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
                       	and JCMonth = @mth and JCTrans = @jctrans
   
                     	select @jctrans = min(JCTrans) 
   					from deleted d 
   					where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum 
   						and JCMonth = @mth and JCTrans > @jctrans
                     	end
   
           		select @mth = min(JCMonth) 
   				from deleted d 
   				where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum and JCMonth > @mth
                 	end
   
             	select @billnum = min(BillNumber) 
   			from deleted d 
   			where JBCo = @co and BillMonth = @billmth and BillNumber > @billnum
             	if @@rowcount = 0 select @billnum = null
             	end
   
    		select @billmth = min(BillMonth) 
   		from deleted d 
   		where JBCo = @co and BillMonth > @billmth
         	if @@rowcount = 0 select @billmth = null
         	end
   
   	select @co = min(JBCo) 
   	from deleted d 
   	where JBCo > @co
      	if @@rowcount = 0 select @co = null
   	end
   */
   --------------------------------  REM'D FOR ISSUE #22126 ----------------------------------------------
   
/*Issue 13667*/
if @purgeyn = 'Y' and @JBIJaudityn = 'Y' return	-- Skip Auditing for Single Bill Delete

Insert bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
Select 'bJBIJ', 'JBCo: ' + convert(varchar(3),d.JBCo) + 'BillMonth: ' + convert(varchar(8), d.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),d.BillNumber) 
	+ 'Line: ' + isnull(convert(varchar(10),d.Line), '') + 'Seq: ' + isnull(convert(varchar(10),d.Seq), '') + 'JCMonth: ' + convert(varchar(8), d.JCMonth, 1) 
	+ 'JCTrans: ' + convert(varchar(10),d.JCTrans), d.JBCo, 'D', null, null, null, getdate(), SUSER_SNAME()
From deleted d
Join bJBCO c with (nolock) on c.JBCo = d.JBCo
Where c.AuditBills = 'Y' and d.AuditYN = 'Y'

return

error:
select @errmsg = @errmsg + ' - cannot delete JBIJ!'

if @openbJBIJcursor = 1
	begin
	close bJBIJ_delete
	deallocate bJBIJ_delete
	select @openbJBIJcursor = 0
	end

RAISERROR(@errmsg, 11, -1);
rollback transaction
   
   
   
  
 







