CREATE proc [dbo].[bspJBTMJCDetailGridFill]
/****************************************************************************************
* CREATED BY: JV 04/22/20
* MODIFIED By:
*
* USED IN:
*	JB JCDetail Refresh Grid 
*
* USAGE:
* 	Finds all valid Cost Trans and inserts them
*
* INPUTS:
*	jbco		 JB Company
*	billmth		 JB Bill Month
*	billnumber	 JB Bill Number
*	line		 JB Bill Number Line
*	seq			 JB Bill Number Line Sequence
*	beginjcmth   Starting JC Month
*   endjcmth     Ending JC Month
*   templateseq  Template Sequence
*	contract	 Contract
*	source		 Source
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
@line int,
@seq int,
@beginjcmth bMonth = null,
@endjcmth bMonth = null,
@templateseq int,
@contract bContract,
@source varchar(2),
@BillGroup bBillingGroup = null,
@laborenddate bDate = null,
@cdcutoff bMonth = null,
@msg varchar(255) output,
@linesadded int output )

AS
BEGIN
	set nocount on

	declare @rcode int 
	select @rcode = 0

	declare @costtrans int, @jcmonth bMonth, @opencursor tinyint, @actualdate bDate = null, @billgroup varchar = null, @amt numeric(15,5)
	,@lineout int, @seqout int, @umout bUM, @hoursout bHrs, @unitsout bUnits, @unitcostout bUnitCost, @costout numeric(15,5), @emgroupout bGroup, @revcodeout bRevCode

	set @linesadded = 0

	begin	/* Begin loop */
  		declare JoinedCursor cursor local fast_forward for

		--Get candidates to be added
		--Query used in JBInit and in F4 lookup for available cost trans
 		select CostTrans, Mth, ActualDate, BillGroup, ActualCost
 		from
			JCCD with (nolock) JOIN JCJM WITH(NOLOCK)  ON  JCJM.Job = JCCD.Job AND JCJM.JCCo = JCCD.JCCo 
			JOIN JCCM ON JCCM.JCCo = JCJM.JCCo AND JCCM.Contract = JCJM.Contract 
			JOIN JBTM ON JBTM.JBCo = JCCM.JCCo AND JBTM.Template = JCCM.JBTemplate

		WHERE 
		JCCD.JCCo = @jbco 
		and ((ActualDate >= @beginjcmth or @beginjcmth is null) and (ActualDate <= @endjcmth or @endjcmth is null))
		and JCJM.Contract = @contract
		and (BillGroup = @BillGroup or @BillGroup is null)
		and Source not in ('JC OrigEst','JC Projctn','JC Progres','JC ChngOrd','PO Entry',CASE JBTM.IncludePOReceipts WHEN 'N' THEN 'PO Receipt' ELSE '' END , 'PO Close','PO Change', 'SL Change','SL Close', 'SL Entry', 'PM Intface', 'AR Receipt')
		and (JBBillNumber is null or JBBillNumber = 0)
		and (JBBillStatus is null or JBBillStatus = 0)
		and (Mth<=@cdcutoff or @cdcutoff is null)

		-- Now we check each candidate, and if they meet our criteria, insert them
		open JoinedCursor
		select @opencursor = 1

	
  		while 1=1
			begin
			fetch next from JoinedCursor into @costtrans, @jcmonth, @actualdate, @billgroup, @amt
			if @@fetch_status <> 0
			begin
				break
			end

			if @source = 'PR'	
         				and @laborenddate is not null and @actualdate > @laborenddate
        				goto NextTrans

			-- check by reusing JBJCCDVal
			exec @rcode = bspJBJCCDVal
				  @jbco
				, @billmth
				, @billnumber
				, @jcmonth--THIS CHANGES EACH LOOP
				, @costtrans-- THIS CHANGES EACH LOOP
				, @line
				, @seq
				, @source --(not used in proc)
				, @templateseq 
				, @msg output

			if @rcode <> 0
			begin
			goto NextTrans
			end
			-- check 2 by reusing TBTandMAddJCTrans (also does some behind the scenes work)
			begin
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
				end

			if @rcode <> 0
				begin
				goto NextTrans
			end
			--Finally, insert
			insert JBIJ (
			JBCo
			,BillMonth
			,BillNumber
			,Line
			,Seq
			,[JCMonth]
			,[JCTrans]
			,[UM]
			,[Hours]
			,[Units]
			,[UnitPrice]
			,[Amt]
			,[EMGroup]
			,[EMRevCode]
			,[BillStatus]
			) 

			values(
			@jbco
			,@billmth
			,@billnumber
			,@line
			,@seq
			,@jcmonth
			,@costtrans
			,@umout
			,@hoursout
			,@unitsout
			,@unitcostout
			,@amt
			,@emgroupout
			,@revcodeout
			,1
			)
			set @linesadded +=1


		NextTrans: 
			end

		if @opencursor = 1
  			begin
  			close JoinedCursor
  			deallocate JoinedCursor
  			select @opencursor = 0
  			end 
	end
END

