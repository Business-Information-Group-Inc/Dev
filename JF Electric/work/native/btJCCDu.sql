
/****** Object:  Trigger dbo.btJCCDu    Script Date: 8/28/99 9:38:23 AM ******/
CREATE TRIGGER [dbo].[btJCCDu] on [dbo].[bJCCD] for update as
/**************************************************************
    * This trigger rejects update in bJCCD (JC Cost Detail)
    * if the following error condition exists:
    * Created By:	JRE 12/10/96
    * Modified By: DanF 06/01/00 Added source for JC MatUse
    *              DanF 06/12/00 Added additional Sources for update source check
    *              DanF 09/27/00 Correct GL Offset Account Validation.
    *				GG 10/28/00 - Added source 'MS Tickets'
    *				GG 04/10/01 - change GL Account validation to use bspGLACfPostable
    *           	GF 04/30/2001 - added JCTransSource and Source for IN Material Orders
    *           	kb 9/4/1 - issue #13963
    *           	kb 10/16/1 - issue #14922
    *           	kb 2/27/2 - issue #16432
    *           	danf 03/29/02 - Added JCTransType of 'IC' for InterCompany Transactions.
    *			  	GF 06/03/2002 - See issue #17480 changing JCCH.UM
    *			  	kb 7/22/2 - issue #18038 - only update billstatus is it is different then what it was before
    *           	DANF 09/06/02 - 17738 Added Phase Group to bspJCADDCOSTTYPE
    *			  	GF 01/30/2003 - issue #19737 - too restrictive on when to update/insert JCCP records. Remmed out.
    *				GF 12/03/2003 - issue #23130 - performance improvements
    *				GF 03/29/2005 - issue #27492 - possible Actual UM is null (JCCD.UM), wrapped in isnull.
    *				GF 01/08/2008 - issue #126441 more performance changes, update JCCP only when we have values.
    *   			JonathanP 01/09/08 - #128879 - Added code to skip procedure if only UniqueAttachID changed.
    *				GF 05/25/2010 - issue #137811 - added offset glco for material use 'JC MatUse' transactions.
    *				GF 08/26/2011 TK-07440 PO Item Line
    *				TL 02/04/2012 TK-12244 modify for SM
	*				GP 12/31/2013 - TFS-65071 Allow source 'JCCostProj' for new projections
	*				GP 1/6/2013 - TFS-69746 Change source 'JCCostProj' to 'PMCostProj'
	*				GF 07/05/2017 TFS-360416
	*             JayR 03/07/2025 VSTS-596396 Add code to set LastModifiedTS so querying table for changes is much faster.
	*             JayR 03/07/2025 VSTS-42913 Check @UM matches bJCCH.UM for Reversing Update step to prevent reversing CurrEstUnits value.
    *
    *      invalid Phase or CostType
    *      invalid GLTransAcct
    *      invalid GLOffsetAcct
    *              TransType not in 'OE' or '- currently only insert are allowed
    *      Still needs check for valid BatchId, inuseBatchId, reversal status, ECM,
    *      postedum, ACO, ACOItem
    *      Updates corresponding fields in JCCP.
    *      note
    *      (Future checks AP, PM, PR, MS, EM, PO, ???)
    *  This trigger does not use a cursor, rather it iterates througt the inserted
    *      table using @JCCo, @Mth & @CostTrans
    *
    **************************************************************/
declare @errmsg varchar(255), @validcnt int, @validcnt2 int, @numrows int, @rcode int,
   		@OrigEstcost bDollar, @OrigEstUnits bUnits, @OrigEstHours bHrs, @override char(1), 
   		@updateflag tinyint, @subtype char(1), @jcco bCompany, @mth bMonth, @costtrans bTrans, 
   		@Job bJob, @PhaseGroup tinyint, @Phase bPhase, @CostType bJCCType, @jctranstype varchar(2),
   		@source bSource, @glco bCompany, @gltransacct bGLAcct, @gloffsetacct bGLAcct, 
   		@reversalstatus tinyint, @PostedUM bUM, @um bUM, @ActualUnitcost bUnitCost, @PerECM bECM, 
   		@ActualHours bHrs, @ActualUnits bUnits, @Actualcost bDollar, @EstHours bHrs, @EstUnits bUnits, 
   		@Estcost bDollar, @ProjHours bHrs,  @ProjUnits bUnits, @Projcost bDollar, @ForecastHours bHrs, 
   		@ForecastUnits bUnits, @Forecastcost bDollar, @totalcmtdUnits bUnits, @totalcmtdcost bDollar, 
   		@remaincmtdUnits bUnits, @remaincmtdcost bDollar, @aco bACO, @acoitem bACOItem, 
   		@billstatus tinyint, @billnum int, @billmth bMonth, @OffsetGLCo bCompany

select @numrows = @@rowcount
if @numrows = 0 return
set nocount on

/***TRIGGER_BYPASS_START***/    /***TRIGGER_BYPASS_END***/

---- skip trigger when only certain columns are updated
IF NOT EXISTS(SELECT 1
		FROM dbo.vfColumnsUpdated(COLUMNS_UPDATED(), 'bJCCD')
		WHERE ColumnsUpdated NOT IN 
			(SELECT col.name 
			FROM sys.columns col WITH (NOLOCK)
			WHERE col.object_id = OBJECT_ID('dbo.bJCCD')
			AND (
				---- user defined columns are fine to change
				col.name LIKE 'ud%'
				OR 
				---- add other columns here that are fine to change
				col.name IN ('InUseBatchId', 'UniqueAttchID','LastModifiedTS')
				) 
			)
		)
	BEGIN
		RETURN;
	END

	UPDATE j
	SET LastModifiedTS = GETDATE()
	FROM dbo.bJCCD j
	  JOIN inserted i
	    ON i.KeyID = j.KeyID;

set @override='N'

-- see if any fields have changed that is not allowed
if update(JCCo) or Update(Mth) or Update(CostTrans)
   	begin
   	select @validcnt = count(*) from inserted i
   	JOIN deleted d ON d.JCCo = i.JCCo and d.Mth=i.Mth and d.CostTrans=i.CostTrans
   	if @validcnt <> @numrows
   		begin
   		select @errmsg = 'Primary key fields may not be changed'
   		GoTo error
   		End
   	End


if @numrows = 1
	begin
   	select @jcco = JCCo, @mth = Mth, @costtrans = CostTrans, @Job = Job, @PhaseGroup = PhaseGroup, @Phase = Phase, 
   		@CostType = CostType, @jctranstype = JCTransType, @source = Source, @glco = GLCo, @gltransacct = GLTransAcct,
   		@gloffsetacct = GLOffsetAcct, @reversalstatus = ReversalStatus, @PostedUM = PostedUM, @um = UM, 
   		@ActualUnitcost = ActualUnitCost, @PerECM = PerECM, @ActualHours = ActualHours, @ActualUnits = ActualUnits, 
   		@Actualcost = ActualCost, @EstHours = EstHours,  @EstUnits = EstUnits, @Estcost = EstCost,
   		@ProjHours = ProjHours, @ProjUnits = ProjUnits, @Projcost = ProjCost, @ForecastHours = ForecastHours, 
   		@ForecastUnits = ForecastUnits, @Forecastcost = ForecastCost, @totalcmtdUnits = TotalCmtdUnits, 
   		@totalcmtdcost = TotalCmtdCost, @remaincmtdUnits = RemainCmtdUnits, @remaincmtdcost = RemainCmtdCost, 
   		@aco = ACO, @acoitem = ACOItem, @billnum = JBBillNumber, @billmth = JBBillMonth, @billstatus = JBBillStatus,
   		----#137811
   		@OffsetGLCo = OffsetGLCo
	from inserted
	end
else
	begin
	---- use a cursor to process each updated row
	declare bJCCD_update cursor LOCAL FAST_FORWARD
   	for select JCCo, Mth, CostTrans, Job, PhaseGroup, Phase, CostType, JCTransType, Source, GLCo, 
   		GLTransAcct, GLOffsetAcct, ReversalStatus, PostedUM, UM, ActualUnitCost, PerECM, 
   		ActualHours, ActualUnits, ActualCost, EstHours, EstUnits, EstCost,ProjHours, ProjUnits, ProjCost,
   		ForecastHours, ForecastUnits, ForecastCost, TotalCmtdUnits, TotalCmtdCost, RemainCmtdUnits, 
   		RemainCmtdCost, ACO, ACOItem, JBBillNumber, JBBillMonth, JBBillStatus,
		----#137811
   		OffsetGLCo
   	from inserted

	open bJCCD_update

	fetch next from bJCCD_update into @jcco, @mth, @costtrans, @Job, @PhaseGroup, @Phase, @CostType,
   		@jctranstype, @source, @glco, @gltransacct, @gloffsetacct, @reversalstatus, @PostedUM, @um, 
   		@ActualUnitcost, @PerECM,  @ActualHours, @ActualUnits, @Actualcost, @EstHours, @EstUnits, 
   		@Estcost, @ProjHours, @ProjUnits, @Projcost, @ForecastHours, @ForecastUnits, @Forecastcost, 
   		@totalcmtdUnits, @totalcmtdcost, @remaincmtdUnits, @remaincmtdcost, @aco, @acoitem, @billnum, @billmth, @billstatus,
		----#137811
   		@OffsetGLCo
   		
	if @@fetch_status <> 0
		begin
		select @errmsg = 'Cursor error'
		goto error
		end
	end



update_check:
---- Validate JC Trans Type
if update(JCTransType)
   	begin
   	if @jctranstype not in ('JC','OE','PF','PE','MU','CA','PR','CO','MS','AP','MO','MS','JB','EM','PO','SL','IN','MI','CV','IC')
   		begin
   		select @errmsg = 'TransType ' + isnull(@jctranstype,'') + ' is invalid.'
   		GoTo error
   		end
   	end

---- validate Source
if update(Source)
   	Begin
   	if @source not in ('AP Entry', 'JC OrigEst','JC CostAdj','JC Projctn', 'JC Progres','JC MatUse',
   				'JC ChngOrd', 'PO Entry', 'PO Close','PO Change', 'PO Receipt', 'SL Change', 'SL Close',
   				'SL Entry', 'PM Intface', 'PR Entry', 'AR Receipt', 'EMRev', 'MS Tickets', 'IN MatlOrd',
   				----TK-07440
   				'JC Plugged', 'PO Dist','SM WorkOrd','PMCostProj')
   		begin
   		select @errmsg = 'Source ' + isnull(@source,'') + ' is invalid.'
   		GoTo error
   		End
   	End

---- reversal status
if update(ReversalStatus)
   	begin
   	if @reversalstatus not in (0,1,2,3)
   		begin
   		select @errmsg = 'Reversal Status '+ convert(varchar(2),isnull(@reversalstatus,'')) + ' is invalid'
   		GoTo error
   		End
   	end

-- PerECM
if update(ActualUnitCost) or update(PerECM)
   	begin
   	if @ActualUnitcost <> 0 and @PerECM not in ('E','C','M')
   		begin
   		select @errmsg = 'PerECM '+ isnull(@PerECM,'') + ' is invalid'
   		GoTo error
   		End
   	end

-- check GL TransAcct
if @gltransacct is not null and update(GLTransAcct)
   	begin
   	exec @rcode = dbo.bspGLACfPostable @glco, @gltransacct, 'J', @errmsg output
   	if @rcode <> 0 goto error
   	End

if @gloffsetacct is not null and update(GLOffsetAcct)
   	begin
   	set @subtype = 'J'
	----#137811
   	if @source = 'JC MatUse' and  @jctranstype = 'IN'
   		begin
   		set @subtype = 'I'
		exec @rcode = dbo.bspGLACfPostable @OffsetGLCo, @gloffsetacct, @subtype, @errmsg output
		if @rcode <> 0 goto error
		end
	else
		begin
		exec @rcode = dbo.bspGLACfPostable @glco, @gloffsetacct, @subtype, @errmsg output
		if @rcode <> 0 goto error
		end
	end
	----#137811

-- validate HQUM
if UPDATE(UM)
   	BEGIN
   	if @um is not null and not exists (select top 1 1 from bHQUM where UM=@um)
   		begin
   		select @errmsg = 'Unit of Measure ' + isnull(@um,'') + ' is invalid'
   		GoTo error
   		End
	END

IF UPDATE(PostedUM)
	BEGIN
   	if @PostedUM is not null and not exists (select top 1 1 from bHQUM where UM=@PostedUM)
   		begin
   		select @errmsg = 'Posted Unit of Measure ' + isnull(@PostedUM,'') + ' is invalid'
   		GoTo error
   		End
   	END

-- Validate JCOD
if update(ACO)
   	begin
   	if @aco is not null or @acoitem is not null
   		begin
   		select @validcnt = count(1) from bJCOD with (nolock)
   		where JCCo=@jcco and Job=@Job and ACO=@aco and ACOItem=@acoitem
   		and PhaseGroup=@PhaseGroup and Phase=@Phase and CostType=@CostType
   		if @validcnt <> 1
   			begin
   			select @errmsg = 'ACO Item is invalid'
   			goto error
   			end
   		end
   	end

-- validate standard phase - if it doesnt exist in JCJP try to add it
if update(Job) or update(Phase)
   	begin
   	exec @rcode = dbo.bspJCADDPHASE @jcco, @Job, @PhaseGroup, @Phase, @override, null, @errmsg output
   	if @rcode<>0 goto error
   	-- if source is PM, the @override must be P
   	if @source = 'PM Intface' select @override = 'P'
   	end

-- validate cost type - if JCCH does not exist try to add it
if update(Job) or update(Phase) or update(CostType)
   	begin
   	exec @rcode = dbo.bspJCADDCOSTTYPE @jcco=@jcco, @job=@Job, @phasegroup=@PhaseGroup, @phase=@Phase,
   						@costtype=@CostType, @override= @override, @msg=@errmsg output
   	if @rcode<>0 goto error
   	end


set @updateflag = 0 -- reset flag for inserted records

nextupdate:
---- update bJCCP - make sure this always the last section of code after all validations
---- read deleted records on the second pass
if @updateflag = 1 
   	begin
   	select @Job = Job, @PhaseGroup = PhaseGroup, @Phase = Phase, @CostType = CostType,
   		   @jctranstype=JCTransType,  @um=UM, @ActualHours = -ActualHours, @ActualUnits = -ActualUnits,
   		   @Actualcost = -ActualCost, @EstHours = -EstHours,  @EstUnits = -EstUnits,  @Estcost = -EstCost,
   		   @ProjHours = -ProjHours, @ProjUnits = -ProjUnits, @Projcost = -ProjCost,
   		   @ForecastHours = -ForecastHours, @ForecastUnits = -ForecastUnits, @Forecastcost = -ForecastCost,
   		   @totalcmtdUnits = -TotalCmtdUnits, @totalcmtdcost = -TotalCmtdCost,
   		   @remaincmtdUnits = -RemainCmtdUnits, @remaincmtdcost = -RemainCmtdCost
   	from deleted where JCCo = @jcco and Mth = @mth and CostTrans = @costtrans
   	end

---- parse out Original amounts only 'OE' are Original Estimates
if @jctranstype='OE'
   	begin
   	select @OrigEstHours=@EstHours, @OrigEstUnits=@EstUnits, @OrigEstcost=@Estcost
   	end
else
   	begin
   	select @OrigEstHours=0, @OrigEstUnits=0, @OrigEstcost=0
   	end

---- parse out Units only if UM = bJCCH.UM 
if isnull(@um,'') <> (select UM from bJCCH where JCCo=@jcco and Job=@Job and PhaseGroup=@PhaseGroup
   						and Phase=@Phase and CostType=@CostType)
begin
   	select @ActualUnits=0, @OrigEstUnits=0, @EstUnits=0, @ProjUnits=0, 
   			@ForecastUnits=0, @totalcmtdUnits=0, @remaincmtdUnits=0
end

---- insert JCCP record if it doesnt exist
if not exists(select top 1 1 from bJCCP where JCCo=@jcco and Job=@Job and PhaseGroup=@PhaseGroup
   						and Phase=@Phase and CostType=@CostType and Mth=@mth)
   	begin
   	insert into bJCCP(JCCo, Job, PhaseGroup, Phase, CostType, Mth)
   	select @jcco, @Job, @PhaseGroup, @Phase, @CostType, @mth
   	end

---- update JCCP record - only when needed values exist
if isnull(@ActualHours,0) <> 0 or isnull(@ActualUnits,0) <> 0 or isnull(@Actualcost,0) <> 0 or
		isnull(@OrigEstHours,0) <> 0 or isnull(@OrigEstUnits,0) <> 0 or isnull(@OrigEstcost,0) <> 0 or
		isnull(@EstHours,0) <> 0 or isnull(@EstUnits,0) <> 0 or isnull(@Estcost,0) <> 0 or
		isnull(@ProjHours,0) <> 0 or isnull(@ProjUnits,0) <> 0 or isnull(@Projcost,0) <> 0 or
		isnull(@ForecastHours,0) <> 0 or isnull(@ForecastUnits,0) <> 0 or isnull(@Forecastcost,0) <> 0 or
		isnull(@totalcmtdUnits,0) <> 0 or isnull(@totalcmtdcost,0) <> 0 or
		isnull(@remaincmtdUnits,0) <> 0 or isnull(@remaincmtdcost,0) <> 0
	begin
	Update bJCCP set ActualHours = ActualHours + @ActualHours,
   				ActualUnits = ActualUnits + @ActualUnits,
   				ActualCost = ActualCost + @Actualcost,
   				OrigEstHours = OrigEstHours + @OrigEstHours,
   				OrigEstUnits = OrigEstUnits + @OrigEstUnits,
   				OrigEstCost = OrigEstCost + @OrigEstcost,
   				CurrEstHours = CurrEstHours + @EstHours,
   				CurrEstUnits = CurrEstUnits + @EstUnits,
   				CurrEstCost = CurrEstCost + @Estcost,
   				ProjHours = ProjHours + @ProjHours,
   				ProjUnits = ProjUnits + @ProjUnits,
   				ProjCost = ProjCost + @Projcost,
   				ForecastHours = ForecastHours + @ForecastHours,
   				ForecastUnits = ForecastUnits + @ForecastUnits,
   				ForecastCost = ForecastCost + @Forecastcost,
   				TotalCmtdUnits = TotalCmtdUnits + @totalcmtdUnits,
   				TotalCmtdCost = TotalCmtdCost + @totalcmtdcost,
   				RemainCmtdUnits = RemainCmtdUnits + @remaincmtdUnits,
   				RemainCmtdCost = RemainCmtdCost + @remaincmtdcost
	where JCCo=@jcco and Job=@Job and PhaseGroup=@PhaseGroup and Phase=@Phase and CostType=@CostType and Mth=@mth
	end

---- ******* Notice *****
---- TotalCmtdUnits is updated by PO/SL/AP - DO NOT update these fields in this trigger
---- if updateflag=0 then we have just update JCCP with the new values
--- now we need to subtract the old values from JCCP
if @updateflag = 0
   	begin
   	set @updateflag = 1
   	GoTo nextupdate
   	End

-- update bJBIJ when JBBillStatus changed
if update(JBBillStatus)
   	begin
   		update bJBIJ set BillStatus = @billstatus 
   		from bJBIJ where JBCo = @jcco and JCMonth = @mth and JCTrans = @costtrans
   		and BillStatus <> @billstatus and BillNumber = @billnum and BillMonth = @billmth

		/* Update Field Ticket if exists on JCCD */
		UPDATE ft SET Status = 'B', JBBillMonth = @billmth, JBBillNumber = @billnum
		FROM dbo.vJCFT ft
		INNER JOIN INSERTED d ON ft.KeyID = d.JCFTKeyID
   		where NOT ft.Status = 'B' AND ISNULL(@billstatus,0) IN (1,2)

		/* Remove Field Ticket from Billed status when last related JCCD record removed from billed status */
		UPDATE ft SET Status = 'A', JBBillMonth = null, JBBillNumber = null
		FROM dbo.vJCFT ft
		INNER JOIN INSERTED d ON ft.KeyID = d.JCFTKeyID
   		where ft.Status = 'B' AND NOT @billstatus IN (1,2)
		AND NOT EXISTS(SELECT 1 FROM dbo.bJCCD WHERE JCCo = ft.JCCo AND JCFTKeyID = ft.KeyID AND ISNULL(JBBillStatus,0) IN (1,2))

   	end



if @numrows > 1
	begin
   	fetch next from bJCCD_update into @jcco, @mth, @costtrans, @Job, @PhaseGroup, @Phase, @CostType,
   		@jctranstype, @source, @glco, @gltransacct, @gloffsetacct, @reversalstatus, @PostedUM, @um, 
   		@ActualUnitcost, @PerECM,  @ActualHours, @ActualUnits, @Actualcost, @EstHours, @EstUnits, 
   		@Estcost, @ProjHours, @ProjUnits, @Projcost, @ForecastHours, @ForecastUnits, @Forecastcost, 
   		@totalcmtdUnits, @totalcmtdcost, @remaincmtdUnits, @remaincmtdcost, @aco, @acoitem, @billnum, 
   		@billmth, @billstatus,
   		----#137811
   		@OffsetGLCo
   		
    	if @@fetch_status = 0 goto update_check

    	close bJCCD_update
    	deallocate bJCCD_update
    	end




Trigger_Skip:
	Return


error:
   	select @errmsg = @errmsg + ' - cannot update Cost Detail!'
   	RAISERROR(@errmsg, 11, -1);
   	rollback transaction
   
   
  
 




