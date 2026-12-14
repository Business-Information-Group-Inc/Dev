    
CREATE TRIGGER [dbo].[btJBIJi] ON [dbo].[bJBIJ]
FOR INSERT AS

/**************************************************************
*	This trigger rejects insert of bJBIJ
*	 if the following error condition exists:
*		none
*
*  Created by: kb 5/15/00
*  Modified by: kb 9/4/1 - issue #13963
*  		ALLENN 11/16/2001 Issue #13667
*  		kb 2/19/2 - issue #16147
*    	kb 2/27/2 - issue #16432
*		kb 7/22/2 - issue #18036 - update JBID with JCTrans/JCMonth if 
*									line is in full detail summary option
*		TJL 09/09/02 - Issue #17620, Correct Source MarkupOpt when 'U' use Rate * Units
*		TJL 10/15/02 - Issue #19005, Correct Insert statement to bHQMA. Do NOT concatenate NULL values
*		TJL 11/12/02 - Issue #19314, Change @seqsumopt datatype from char(1) to tinyint
*		TJL 06/16/03 - Issue #21410, UnitPrice could change, update JBID accordingly
*		TJL 09/08/03 - Issue #22126, Speed enhancement, remove psuedo cursor, suspend during Resequencing
*		TJL 03/15/04 - Issue #24051, Correct Keystring, Converted BillMonth
*		TJL 05/10/04 - Issue #24566, Correct incorrect (convert(varchar(), ____)) statements thru-out
*		TJL 05/14/04 - Issue #22526, Accurately accumulate JBID UM, Units, UnitPrice, ECM.  Phase #1
*		TJL 06/24/04 - Issue #24915, Increase Accuracy of JBID.SubTotal
*		TJL 12/14/04 - Issue #26526, Treat EM Equip transactions as Hourly based when RevCode is NULL
*		TJL 09/14/06 - Issue #122403, Show UM, Units, UnitPrice, ECM for NULL Material when SummaryOpt = 1 (Full Detail)
*		TJL 10/09/06 - Issue #122360, Related to Issue #26526 above.  Needed further adjustments.
*
*
**************************************************************/
declare @errmsg varchar(255), @validcnt int, @numrows int,  
   	@co bCompany, @mth bMonth, @billnum int, @line int, @jccdtrans bTrans,
	@billstatus tinyint, @billmth bMonth, @jbidseq int, @jbum bUM, @hours bHrs,
	@units bUnits, @seqsumopt tinyint, @markupopt char(1), @openbJBIJcursor int,
   	@purgeyn bYN, @JBIJaudityn bYN, @jbidum bUM, @priceopt char(1),
   	@jccdmatlgroup bGroup, @jccdmaterial bMatl, @jccdinco bCompany, @jccdloc bLoc,
   	@jccdcosttype bJCCType, @jccdphasegrp bGroup, @ctcategory char(1), 
   	@jctranstype char(2), @updateUPflag bYN, @updateUPtype char(1),
   	@conversion bUnitCost, @jbidunits bUnits, @jbidhrs bHrs, @jbidsubtotal numeric(15,5),
   	@jbidecm bECM, @jbidmatl bMatl, @emrcbasis char(1), @emgroup bGroup, @emrevcode bRevCode,
   	@addunitsYN bYN, @addhrsYN bYN, @calcUPflag char(1), @jbijcount int,
   	@Hbasiscount int, @Ubasiscount int, @ecmfactor smallint
   
-- @seq int, @amt bDollar, 

select @numrows = @@rowcount, @openbJBIJcursor = 0

if @numrows = 0 return
set nocount on

declare bJBIJ_insert cursor local fast_forward for
select i.JBCo, i.BillMonth, i.BillNumber, i.Line, i.Seq, i.JCMonth, i.JCTrans,
	i.BillStatus, i.UM, i.Hours, i.Units, i.AuditYN, i.Purge,
	c.MatlGroup, c.Material, c.INCo, c.Loc, c.CostType, c.PhaseGroup, 
	c.JCTransType, i.EMGroup, i.EMRevCode
from inserted i
join bJCCD c with (nolock) on c.JCCo = i.JBCo and c.Mth = i.JCMonth and c.CostTrans = i.JCTrans
   
open bJBIJ_insert
select @openbJBIJcursor = 1
   
fetch next from bJBIJ_insert into @co, @billmth, @billnum, @line, @jbidseq, @mth, @jccdtrans,
	@billstatus, @jbum, @hours, @units, @JBIJaudityn, @purgeyn,
	@jccdmatlgroup, @jccdmaterial, @jccdinco, @jccdloc, @jccdcosttype, @jccdphasegrp,
	@jctranstype, @emgroup, @emrevcode
while @@fetch_status = 0
	begin
	select @updateUPtype = 'Z', @updateUPflag = 'Y', 		-- reset flags
		@emrcbasis = null, @jbijcount = 0, @Hbasiscount = 0, @Ubasiscount = 0
   
   	/* If purge flag is set to 'Y', one condition exists.
   		1) Bill Lines or Detail sequences are being resequenced.  Since all values
   		   have already been established in all related tables, there is no need
   		   to perform trigger updates. */
   	if @purgeyn = 'Y' and @JBIJaudityn = 'N' 	-- Resequence operation
   		begin
   		if @openbJBIJcursor = 1
   			begin
   			close bJBIJ_insert
   			deallocate bJBIJ_insert
   			select @openbJBIJcursor = 0
   			end
   		return		
   		end
   
   	/* Obtain some values to use for further updates to other tables. */
   	select @jbijcount = count(*)
   	from bJBIJ with (nolock)
   	where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
   		and Line = @line and Seq = @jbidseq 
   		and (JCMonth <> @mth or (JCMonth = @mth and JCTrans <> @jccdtrans))
   
   	select @jbidum = d.UM, @jbidunits = d.Units, @jbidhrs = d.Hours, @jbidsubtotal = SubTotal,
   		@jbidecm = isnull(ECM, 'E'), @jbidmatl = Material
   	from bJBID d with (nolock)			
   	where d.JBCo = @co and d.BillMonth = @billmth and d.BillNumber = @billnum
   		and d.Line = @line and d.Seq = @jbidseq 
   
	select @ecmfactor = case isnull(@jbidecm, 1)
   					when 'E' then 1
   					when 'C' then 100
   					when 'M' then 1000 end
   	
   	select @seqsumopt = l.TemplateSeqSumOpt, @markupopt = l.MarkupOpt, @priceopt = s.PriceOpt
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
   
   		if @jbijcount = 0
   			begin	/* Begin First J record */
   			if @jbidmatl is null
   				begin
   				/* UM, Units, UnitPrice, ECM will remain 0.00/null */
   				select @updateUPflag = 'N'
   				goto BeginUpdate
   				end
   			else
   				begin
   				/* First record update and Material values, UM, Units, UnitPrice,
   				   ECM, are valid and should be updated. */
   				select @updateUPflag = 'Y', @conversion = 1
   				goto BeginUpdate
   				end
   			end		/* End First J record */
   		else
   			begin	/* Begin J Count not Zero */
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
   			end		/* End J Count not Zero */
   		end		/* End Material Type evaluation */
   
   	if @jctranstype in ('PR') and @ctcategory = 'L'
   		begin	/* Begin Labor HRS evaluation */
   		select @updateUPtype = 'L'
   		select @updateUPflag = 'Y'
   		goto BeginUpdate	
   		end		/* End Labor HRS evaluation */
   	
   	if @jctranstype in ('EM',/*'MS', 'PR',*/ 'JC') and @ctcategory = 'E'	--<-- Most Always will be 'EM' 'E'
   		begin	/* Begin Equipment evaluation */
   		select @updateUPtype = 'E'
   
   		if @jbijcount = 0
   			begin
   			/* First record. Do the update as is. */
   			select @updateUPflag = 'Y', @addunitsYN = 'Y', @addhrsYN = 'Y', @calcUPflag = 'I' 
   			goto BeginUpdate
   			end
   		else
   			begin 	/* Begin J Count not Zero */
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
 					and (j.JCMonth <> @mth or (j.JCMonth = @mth and j.JCTrans <> @jccdtrans))
   		
   				select @Ubasiscount = Count(*)
   				from bJBIJ j with (nolock)
   				join bEMRC e with (nolock) on e.EMGroup = j.EMGroup and e.RevCode = j.EMRevCode
   				where j.JBCo = @co and j.BillMonth = @billmth and j.BillNumber = @billnum
   					and j.Line = @line and j.Seq = @jbidseq and e.Basis = 'U' and j.UM = @jbum 
   					and (j.JCMonth <> @mth or (j.JCMonth = @mth and j.JCTrans <> @jccdtrans))
   
   				if @emrcbasis = 'H' or @emrcbasis is null	--A Null EM RevCode is Hourly based
   					begin
   					if (@Hbasiscount = @jbijcount) and @jbidsubtotal = 0 
   						begin
   						/* Offsetting values:  All existing records are Hourly based.  Update Hourly Yes. */
   						select @updateUPflag = 'Y', @addunitsYN = 'N', @addhrsYN = 'Y', @calcUPflag = 'H'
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
   					if (@Ubasiscount = @jbijcount) and @jbidsubtotal = 0 
   						begin
   						/* Offsetting values:  All existing records are Unit based.  Update Units Yes. 
   						   Unfortunately (Unlike Hourly Based), there is no way to know the difference
   						   between whether JBID Units/Hrs are currently 0 because they were purposely
   						   set that way due to Mixed UM (or Mixed Hourly/Unit based) or if so because
   						   of the very unlikely possibility that transactions have been added in such
   						   a way leaving the exact combination of transactions that exactly cancel each
   						   other out.  In this case, it is highly unlikely that we had a mixed bag
   						   resulting in 0 and then the user deleted transactions leaving only the same
   						   type of transactions.  Therefore we will play the odds and allow the update
   						   as though all existing transaction are similar but canceling each out */
   						select @updateUPflag = 'Y', @addunitsYN = 'Y', @addhrsYN = 'N', @calcUPflag = 'U'
   						goto BeginUpdate
   						end
   					else	
   						begin
   						/* This seq contains a mixed bag. Update No, leaving values at 0.00/null */
   						select @updateUPflag = 'N'
   						goto BeginUpdate
   						end
   					end
   				end		/* End JBID is Basis is unknown */
   		
   			/* #2 */
   			if @jbidunits <> 0 and @jbidhrs = 0
   				begin	/* Begin JBID is UnitsBased */
   				select @updateUPflag = 'Y', @addunitsYN = 'Y', @addhrsYN = 'N', @calcUPflag = 'U' 
   				goto BeginUpdate		
   				end 	/* End JBID is UnitsBased */
   		
   			/* #3 */
   			if @jbidhrs <> 0 and @jbidunits = 0
   				begin	/* Begin JBID is Hours Based */
   				select @updateUPflag = 'Y', @addunitsYN = 'N', @addhrsYN = 'Y', @calcUPflag = 'H'
   				goto BeginUpdate
   				end  	/* End JBID is Hours Based */	
   		
   			/* #4 */
   			if @jbidhrs <> 0 and @jbidunits <> 0
   				begin	/* Begin JBID is TimeUnits Hours Based */
   				select @updateUPflag = 'Y', @addunitsYN = 'Y', @addhrsYN = 'Y', @calcUPflag = 'U'
   				goto BeginUpdate	
   				end		/* End JBID is TimeUnits Hours Based */
   			end 	/* End J Count not Zero */			
   		end		/* End Equipment evaluation */
   
   /************************************** UPDATE SECTION **************************************************/	
   BeginUpdate:
   	update bJCCD 
   	set JBBillStatus = @billstatus, JBBillNumber = @billnum,
   	  JBBillMonth = @billmth
   	from bJCCD d 
   	where JCCo = @co and Mth = @mth and CostTrans = @jccdtrans
   	if @@rowcount = 0
   	    begin
   	    select @errmsg = 'Error updating JCCD'
   	    goto error
   	    end
   
   	/* The Update statement appears complex and needs to be. Break it down to individual
   	   operations when evaluating it.  The isnull() function is in place because there are 
   	   times when the Update for a particular field is to be ignored or left alone.  In
   	   these instances, the isnull() function will simply put back in what already exists. */	
   	update bJBID 
   	set Hours = isnull((case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then j.Hours + i.Hours		-- Not Necessary, left for consistency
   					when 'L' then j.Hours + i.Hours
   					when 'E' then case @addhrsYN when 'Y' then j.Hours + i.Hours end	
   					else j.Hours + i.Hours end			-- Should be 0 + 0
   				end),j.Hours),
   	  	Units = isnull((case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then j.Units + (i.Units * isnull(@conversion,1))
   					when 'L' then j.Units + i.Units		-- Not Necessary, left for consistency
   					when 'E' then case @addunitsYN when 'Y' then j.Units + i.Units end
   					else j.Units + i.Units end			-- Should be 0 + 0
   				end),j.Units),
   		UnitPrice = isnull((case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then case when (j.Units + (i.Units * isnull(@conversion,1))) = 0 then 0			 
   							else ((j.SubTotal + i.Amt)/(j.Units + (i.Units * isnull(@conversion,1)))) * @ecmfactor end		
   					when 'L' then case when (j.Hours + i.Hours) = 0 then 0
   							else (j.SubTotal + i.Amt)/(j.Hours + i.Hours) end
   					when 'E' then case isnull(@emrcbasis,'')
   						when 'U' then case @calcUPflag 
   							when 'U' then case when (j.Units + i.Units) = 0 then 0 
   								else ((j.SubTotal + i.Amt)/(j.Units + i.Units)) * @ecmfactor end 	-- @ecmfactor always 1 here
   							when 'I' then i.UnitPrice end
   						when 'H' then case @calcUPflag
   							when 'H' then case when (j.Hours + i.Hours) = 0 then 0 
   								else (j.SubTotal + i.Amt)/(j.Hours + i.Hours) end
   							when 'U' then case when (j.Units + i.Units) = 0 then 0 
   								else ((j.SubTotal + i.Amt)/(j.Units + i.Units)) * @ecmfactor end 	-- @ecmfactor always 1 here
   							when 'I' then i.UnitPrice end
   						when '' then case @calcUPflag
   							when 'H' then case when (j.Hours + i.Hours) = 0 then 0 
   								else (j.SubTotal + i.Amt)/(j.Hours + i.Hours) end
   							when 'I' then i.UnitPrice end
   						end									
   					else i.UnitPrice end				-- Should be 0
   				end),j.UnitPrice), 	
   	  	SubTotal = j.SubTotal + i.Amt,
     		MarkupTotal = isnull((case @markupopt when 'U' then 
   						case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then (j.MarkupRate * (j.Units + (i.Units * isnull(@conversion,1)))) + j.MarkupAddl
   					when 'E' then case @addunitsYN when 'Y' then (j.MarkupRate * (j.Units + i.Units)) + j.MarkupAddl end
   					else (j.MarkupRate * (j.Units + i.Units)) + j.MarkupAddl end
   				end
   			else (j.MarkupRate * (j.SubTotal + i.Amt)) + j.MarkupAddl end),j.MarkupTotal),
     		Total = isnull(((j.SubTotal + i.Amt) + case @markupopt when 'U' then 
   						case @updateUPflag when 'Y' then case @updateUPtype
   					when 'M' then ((j.MarkupRate * (j.Units + (i.Units * isnull(@conversion,1)))) + j.MarkupAddl)
   					when 'E' then case @addunitsYN when 'Y' then ((j.MarkupRate * (j.Units + i.Units)) + j.MarkupAddl) end
   					else ((j.MarkupRate * (j.Units + i.Units)) + j.MarkupAddl) end
   				end
   			else ((j.MarkupRate * (j.SubTotal + i.Amt)) + j.MarkupAddl) end),j.Total),
   	  	AuditYN = 'N', 
   		JCMonth = case when @seqsumopt = 1 then @mth else null end, 
   		JCTrans = case when @seqsumopt = 1 then @jccdtrans else null end
   	from bJBID j 
   	join inserted i on i.JBCo = j.JBCo and i.BillMonth = j.BillMonth 
   		and i.BillNumber = j.BillNumber and i.Line = j.Line and i.Seq = j.Seq 
   	where j.JBCo = @co and j.BillMonth = @billmth and j.BillNumber = @billnum 
   		and j.Line = @line and j.Seq = @jbidseq and i.JCMonth = @mth 
   		and i.JCTrans = @jccdtrans and i.BillStatus = 1
   	
   	update bJBID 
   	set AuditYN = 'Y'
   	from bJBID j 
   	join inserted i on i.JBCo = j.JBCo and i.BillMonth = j.BillMonth 
   		and i.BillNumber = j.BillNumber and i.Line = j.Line and i.Seq = j.Seq
   	where j.JBCo = @co and j.BillMonth = @billmth and j.BillNumber = @billnum 
   		and j.Line = @line and j.Seq = @jbidseq and i.JCMonth = @mth 
   		and i.JCTrans = @jccdtrans and i.BillStatus = 1
   
   	fetch next from bJBIJ_insert into @co, @billmth, @billnum, @line, @jbidseq, @mth, @jccdtrans,
   		@billstatus, @jbum, @hours, @units, @JBIJaudityn, @purgeyn,
   		@jccdmatlgroup, @jccdmaterial, @jccdinco, @jccdloc, @jccdcosttype, @jccdphasegrp,
   		@jctranstype, @emgroup, @emrevcode
   	end
   
   if @openbJBIJcursor = 1
   	begin
   	close bJBIJ_insert
   	deallocate bJBIJ_insert
   	select @openbJBIJcursor = 0
   	end
   
   --------------------------------  REM'D FOR ISSUE #22126 ----------------------------------------------
   /*
   select @co = min(JBCo) from inserted i
   while @co is not null
   	begin
   	select @billmth = min(BillMonth) 
   	from inserted i 
   	where JBCo = @co
   	while @billmth is not null
       	begin
       	select @billnum = min(BillNumber) 
   		from inserted i 
   		where JBCo = @co and BillMonth = @billmth
        	while @billnum is not null
           	begin
           	select @mth = min(JCMonth) 
   			from inserted i 
   			where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
            	while @mth is not null
              		begin
                   select @jccdtrans = min(JCTrans) 
   				from inserted i 
   				where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
                   	and JCMonth = @mth
                   while @jccdtrans is not null
   					begin
   					select @billstatus = BillStatus, @hours = Hours, @units = Units
   					from inserted 
   					where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
   					  	and JCMonth = @mth and JCTrans = @jccdtrans
   
   					select @line = Line, @jbidseq = Seq 
   					from inserted 
   					where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
   					  	and JCMonth = @mth and JCTrans = @jccdtrans
   
                       select @jccdtrans = min(JCTrans) 
   					from inserted i 
   					where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
                         	and JCMonth = @mth and JCTrans > @jccdtrans
                       if @@rowcount = 0 select @jccdtrans = null
                       end
   
                   select @mth = min(JCMonth) 
   				from inserted i 
   				where JBCo = @co and BillMonth = @billmth and BillNumber = @billnum
                     	and JCMonth > @mth
                   if @@rowcount = 0 select @mth = null
                   end
   
          		select @billnum = min(BillNumber) 
   			from inserted i 
   			where JBCo = @co and BillMonth = @billmth and BillNumber > @billnum
             	if @@rowcount = 0 select @billnum = null
            	end
   
        	select @billmth = min(BillMonth) 
   		from inserted i 
   		where JBCo = @co and BillMonth > @billmth
        	if @@rowcount = 0 select @billmth = null
         	end
   
   	select @co = min(JBCo) 
   	from inserted i 
   	where JBCo > @co
   	if @@rowcount = 0 select @co = null
   	end
   */
   --------------------------------  REM'D FOR ISSUE #22126 ----------------------------------------------
   
   /*Issue 13667*/
   Insert bHQMA (TableName, KeyString, Co, RecType, FieldName, OldValue, NewValue, [DateTime], UserName)
   Select 'bJBIJ', 'JBCo: ' + convert(varchar(3),i.JBCo) + 'BillMonth: ' + convert(varchar(8), i.BillMonth,1) + 'BillNumber: ' + convert(varchar(10),i.BillNumber) + 'Line: ' + isnull(convert(varchar(10),i.Line),'') + 'Seq: ' + isnull(convert(varchar(10),i.Seq),'') + 'JCMonth: ' + convert(varchar(8),i.JCMonth,1) + 'JCTrans: ' + convert(varchar(10),i.JCTrans),i.JBCo, 'A', null, null, null, getdate(), SUSER_SNAME()
   From inserted i
   Join bJBCO c with (nolock) on c.JBCo = i.JBCo
   Where c.AuditBills = 'Y' and i.AuditYN = 'Y'
   
   return
   
   error:
   select @errmsg = @errmsg + ' - cannot insert JBIJ!'
   
   if @openbJBIJcursor = 1
   	begin
   	close bJBIJ_insert
   	deallocate bJBIJ_insert
   	select @openbJBIJcursor = 0
   	end
   
   RAISERROR(@errmsg, 11, -1);
   
   rollback transaction
   
   
  
 





