CREATE proc [dbo].[bspJBTMJCDetailGridFillAll]
/****************************************************************************************
* CREATED BY: JV 04/22/20
* MODIFIED By:
*	RS 06/26/26 - VSTS-400660 - Add support for truly new costs that don't yet have
*				  bill structure (JBIL lines / JBID sequences). Previously, only costs 
*				  matching existing JBID records would be picked up. Now, new costs are
*				  processed first via bspJBTandMAddJCTrans (which creates JBIL/JBID as 
*				  needed), then inserted into JBIJ. The existing SeqCursor remains as a
*				  fallback for re-adding previously deleted detail on existing sequences.
*
* USED IN:
*	JB All JC Detail Refresh Grid
*
* USAGE:
* 	Finds all valid Cost Trans for a bill and inserts them by calling bspJBTMJCDetailGridFill
*
* INPUTS:
*	jbco		 JB Company
*	billmth		 JB Bill Month
*	billnumber	 JB Bill Number
*	beginjcmth   Starting JC Month
*   endjcmth     Ending JC Month
*	contract	 Contract
*	BillGroup	 JB Bill Group
*	laborenddate Labor End Date
*   cdcutoff     Cost Detail Cutoff Month
*
*
* OUTPUTS:
*	msg
*	linesadded	 Total amount of lines inserted
*****************************************************************************************/
   
(@jbco bCompany,
@billmth bMonth,
@billnumber int,
@beginjcmth bMonth = null,
@endjcmth bMonth = null,
@contract bContract,
@BillGroup bBillingGroup = null,
@laborenddate bDate = null,
@cdcutoff bMonth = null,
@msg varchar(255) output,
@linesadded int output )
AS
BEGIN
	set nocount on
	declare @rcode int 
	select @rcode = 0, @linesadded = 0
	declare @line int, @seq int, @templateseq int, @source varchar(2), @lines int = 0
	-----------------------------------------------------------------------------------------------
	-- PHASE 1: Process new costs that don't yet have matching bill structure.
	-- bspJBTandMAddJCTrans handles creating JBIL lines and JBID sequences internally,
	-- so we can call it directly without going through bspJBJCCDVal (which rejects costs
	-- that don't match existing lines/sequences).
	-----------------------------------------------------------------------------------------------
	declare @costtrans int, @jcmonth bMonth, @actualdate bDate, @amt numeric(15,5)
	declare @lineout int, @seqout int, @umout bUM, @hoursout bHrs, @unitsout bUnits
	declare @unitcostout bUnitCost, @costout numeric(15,5), @emgroupout bGroup, @revcodeout bRevCode
	declare @jcsource char(10)
	declare NewCostCursor cursor local fast_forward for
		select d.CostTrans, d.Mth, d.ActualDate, d.ActualCost, d.Source
		from
			JCCD d with (nolock) 
			JOIN JCJM WITH(NOLOCK) ON JCJM.Job = d.Job AND JCJM.JCCo = d.JCCo 
			JOIN JCCM ON JCCM.JCCo = JCJM.JCCo AND JCCM.Contract = JCJM.Contract 
			JOIN JBTM ON JBTM.JBCo = JCCM.JCCo AND JBTM.Template = JCCM.JBTemplate
		WHERE 
			d.JCCo = @jbco 
			and ((d.ActualDate >= @beginjcmth or @beginjcmth is null) 
				and (d.ActualDate <= @endjcmth or @endjcmth is null))
			and JCJM.Contract = @contract
			and (JCCM.BillGroup = @BillGroup or @BillGroup is null)
			and d.Source not in ('JC OrigEst','JC Projctn','JC Progres','JC ChngOrd','PO Entry',
				CASE JBTM.IncludePOReceipts WHEN 'N' THEN 'PO Receipt' ELSE '' END,
				'PO Close','PO Change','SL Change','SL Close','SL Entry','PM Intface','AR Receipt')
			and (d.JBBillNumber is null or d.JBBillNumber = 0)
			and (d.JBBillStatus is null or d.JBBillStatus = 0)
			and (d.Mth <= @cdcutoff or @cdcutoff is null)
			-- Only process costs that are NOT already on this bill (JBIJ)
			and not exists (
				select 1 from JBIJ j with (nolock)
				where j.JBCo = @jbco and j.BillMonth = @billmth 
					and j.BillNumber = @billnumber
					and j.JCMonth = d.Mth and j.JCTrans = d.CostTrans
			)
	open NewCostCursor
	fetch next from NewCostCursor into @costtrans, @jcmonth, @actualdate, @amt, @jcsource
	while @@fetch_status = 0
	begin
		if @jcsource = 'PR Entry' and @laborenddate is not null and @actualdate > @laborenddate
			goto NextNewCost
		-- bspJBTandMAddJCTrans handles all structure creation:
		--   1) Determines template sequence for this cost type/category
		--   2) Determines line key and creates JBIL line if needed (via bspJBTandMAddLine/AddLineTwo)
		--   3) Determines detail key and creates JBID sequence if needed (via bspJBTandMAddLineSeq)
		--   4) Inserts JBID record with proper values
		--   5) Returns the determined line, seq, and calculated values
		exec @rcode = bspJBTandMAddJCTrans
			 @jbco
			,@billmth
			,@billnumber
			,@jcmonth
			,@costtrans
			,@lineout output
			,@seqout output
			,@umout output
			,@hoursout output
			,@unitsout output
			,@unitcostout output
			,@costout output
			,@emgroupout output
			,@revcodeout output
			,@msg output
		if @rcode <> 0
			goto NextNewCost
		-- Final safety check: ensure this transaction wasn't just added by a prior iteration
		if exists (
			select 1 from JBIJ with (nolock)
			where JBCo = @jbco and BillMonth = @billmth and BillNumber = @billnumber
				and JCMonth = @jcmonth and JCTrans = @costtrans
		)
			goto NextNewCost
		-- Insert the JC detail record
		insert JBIJ (
			JBCo, BillMonth, BillNumber, Line, Seq,
			[JCMonth], [JCTrans], [UM], [Hours], [Units],
			[UnitPrice], [Amt], [EMGroup], [EMRevCode], [BillStatus]
		) 
		values (
			@jbco, @billmth, @billnumber, @lineout, @seqout,
			@jcmonth, @costtrans, @umout, @hoursout, @unitsout,
			@unitcostout, @amt, @emgroupout, @revcodeout, 1
		)
		set @linesadded = @linesadded + 1
	NextNewCost:
		select @rcode = 0  -- Reset for next iteration
		fetch next from NewCostCursor into @costtrans, @jcmonth, @actualdate, @amt, @jcsource
	end
	
	close NewCostCursor
	deallocate NewCostCursor
	-----------------------------------------------------------------------------------------------
	-- PHASE 2: Original logic - iterate existing JBID records and fill any remaining detail.
	-- This handles edge cases where costs match existing sequences but weren't picked up above
	-- (e.g., re-adding previously deleted detail). bspJBJCCDVal will skip costs already in JBIJ.
	-----------------------------------------------------------------------------------------------
	declare SeqCursor cursor local fast_forward for
	select Line, Seq, TemplateSeq, Source from JBID where JBCo = @jbco and BillMonth = @billmth and BillNumber = @billnumber
	open SeqCursor
	fetch next from SeqCursor into @line, @seq, @templateseq, @source
	while @@fetch_status = 0
	begin
		exec @rcode = bspJBTMJCDetailGridFill @jbco, @billmth, @billnumber, @line, @seq, @beginjcmth, @endjcmth, @templateseq, @contract, @source, @BillGroup, @laborenddate, @cdcutoff, @msg output, @lines output
		select @linesadded = @linesadded + @lines
	fetch next from SeqCursor into @line, @seq, @templateseq, @source
	end
	
	close SeqCursor
	deallocate SeqCursor
	return @rcode
END

