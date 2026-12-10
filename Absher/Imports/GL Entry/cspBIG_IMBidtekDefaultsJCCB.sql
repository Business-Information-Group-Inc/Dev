CREATE OR ALTER PROCEDURE [dbo].[cspBIG_IMBidtekDefaultsJCCB]
/***********************************************************
* CREATED BY: Danf
*  Modified: GG 11/27/00 - changed datatype from bAPRef to bAPReference
*			DANF 01/24/02 - Add default for Transaction Type, JC Transction Type, and Reversal Account
*			DANF 03/19/02 - Added Record Type
*			DANF 06/13/02 - Added ToJCCo
*			DANF 09/05/02 - 17738 Added Phase Group to bspJCVCostTypewithHrs & bspJCCAGlacctDflt
*			CC	  02/18/09 - Issue #24531 - Use default only if set to overwrite or value is null
*			CC  05/29/09 - Issue #133516 - Correct defaulting of Company
*			CHS 07/13/2009	-	issue #134510
*			GF  06/25/2010 - issue #135813 expanded SL to varchar(30)
*			AMR 01/12/11 - Issue #142350, making case sensitive by removing unused vars and renaming same named variables
*			TRL  07/27/2011  TK-07143  Expand bPO parameters/varialbles to varchar(30)
*			AW 2/28/2013 - TFS 40559 supply a default for JCTransType because validation will error if null also fixed incorrect joins
*			AMR 09/10/14 - Issue #97524, BP007 - Declare variables without length cleaning up
*			AJW 12/3/14 - TFS 104563 - Fixed intercompany trans
*			ADL 03/16/2015 TFS#105420 Changed out ISNUMERIC for new function [dbo].[vfIsNumeric], begin/end/go, schema add
*			GF 05/08/2015 TFS-89466 use viewpoint default for actual date
*			JP 08/01/2016 - TFS 101921	Added Local FAST_FORWARD for read only cursors.
*										Added schema name to objects
*										Removed unused variables
*
* Usage:
*	Used by Imports to create values for needed or missing
*      data based upon Bidtek default rules.
*
* Input params:
*	@ImportId	Import Identifier
*	@ImportTemplate	Import ImportTemplate
*
* Output params:
*	@msg		error message
*
* Return code:
*	0 = success, 1 = failure
************************************************************/
   
(@Company bCompany, @ImportId varchar(20), @ImportTemplate varchar(20), @Form varchar(20), @rectype varchar(30), @msg varchar(120) output)

as   

BEGIN

	set nocount on
   
	   declare @rcode int, @desc varchar(120), @ynphasegroup bYN, @ynglco bYN, @yngltransacct bYN, @ynum bYN,  @ynToJCCo bYN,
				@CompanyID int, @defaultvalue varchar(30), @ReversalStatusID int, @TransTypeID int,  @JCTransTypeID int,
				@Source varchar(10) -- issue #134510
				,@ynTransType bYN, @OffestGLCoID INT, @ynActualDate bYN
   
	   /* check required input params */
   
	   if @ImportId is null
		 begin
		 select @desc = 'Missing ImportId.', @rcode = 1
		 goto bspexit
		 end
	   if @ImportTemplate is null
		 begin
		 select @desc = 'Missing ImportTemplate.', @rcode = 1
		 goto bspexit
		 end
   
	   if @Form is null
		 begin
		 select @desc = 'Missing Form.', @rcode = 1
		 goto bspexit
		end
	   --
	   -- Check ImportTemplate detail for columns to set Bidtek Defaults
	   select IMTD.DefaultValue
	   From dbo.IMTD
	   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'
   
	   if @@rowcount = 0
		 begin
		 select @desc='No Bidtek Defaults set up for ImportTemplate ' + @ImportTemplate +'.', @rcode=1
		 goto bspexit
		 end
   
	   DECLARE 
				  @OverwriteTransType 	 		 bYN
				, @OverwriteReversalStatus 	 	 bYN
				, @OverwriteJCTransType 	 	 bYN
				, @OverwritePhaseGroup 	 		 bYN
				, @OverwriteToJCCo 	 			 bYN
				, @OverwriteGLCo 	 			 bYN
				, @OverwriteGLTransAcct 	 	 bYN
				, @OverwriteUM 	 				 bYN
				
				, @OverwriteCo					 bYN
				, @OverwriteOffestGLCo			 bYN
				, @OverwriteActualDate			 bYN
				,	@IsPhaseGroupEmpty 		 bYN
				,	@IsGLCoEmpty 			 bYN
				,	@IsTransTypeEmpty 		 bYN
				,	@IsUMEmpty 				 bYN
				,	@IsToJCCoEmpty 			 bYN
				,	@IsActualDateEmpty 		 bYN
				,	@IsGLTransAcctEmpty 	 bYN
				
   
		SELECT @OverwriteTransType = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'TransType', @rectype);
		SELECT @OverwriteReversalStatus = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'ReversalStatus', @rectype);
		SELECT @OverwriteJCTransType = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'JCTransType', @rectype);
		SELECT @OverwritePhaseGroup = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'PhaseGroup', @rectype);
		SELECT @OverwriteToJCCo = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'ToJCCo', @rectype);
		SELECT @OverwriteGLCo = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'GLCo', @rectype);
		SELECT @OverwriteGLTransAcct = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'GLTransAcct', @rectype);
		SELECT @OverwriteUM = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'UM', @rectype);
		
		SELECT @OverwriteCo = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'Co', @rectype);
		SELECT @OverwriteOffestGLCo = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'OffsetGLCo', @rectype);
		SELECT @OverwriteActualDate = dbo.vfIMTemplateOverwrite(@ImportTemplate, @Form, 'ActualDate', @rectype);

	   select @CompanyID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue From dbo.IMTD
	   inner join dbo.DDUD on IMTD.Identifier = DDUD.Identifier and DDUD.Form = @Form
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'Co'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]'  AND (ISNULL(@OverwriteCo, 'Y') = 'Y') 
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = @Company
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @CompanyID
		end

	   select @OffestGLCoID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue From dbo.IMTD
	   inner join dbo.DDUD on IMTD.Identifier = DDUD.Identifier and DDUD.Form = @Form
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'OffsetGLCo'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]'  AND (ISNULL(@OverwriteOffestGLCo, 'Y') = 'Y') 
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = @Company
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @OffestGLCoID
		end
   
	   select @TransTypeID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'TransType'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteTransType, 'Y') = 'Y')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = 'A'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @TransTypeID
		end
   
	   select @ReversalStatusID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'ReversalStatus'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteReversalStatus, 'Y') = 'Y')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = '0'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @ReversalStatusID
		end
   
	   select @JCTransTypeID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'JCTransType'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteJCTransType, 'Y') = 'Y')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = 'JC'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @JCTransTypeID
		end
   
		-- issue #134510
	   select @Source = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'Source'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteReversalStatus, 'Y') = 'Y')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = 'JC CostAdj'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @Source
		end

	   select @Source = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'ActualDate'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteActualDate, 'Y') = 'Y')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = convert(varchar(20), dbo.vfDateOnly(),101)
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @Source
		end

	   ----------------------------
	   select @CompanyID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'Co'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]'  AND (ISNULL(@OverwriteCo, 'Y') = 'N') 
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = @Company
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @CompanyID
		end
   
	   select @TransTypeID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'TransType'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteTransType, 'Y') = 'N')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = 'A'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @TransTypeID
		  AND IMWE.UploadVal IS NULL
		end
   
	   select @ReversalStatusID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'ReversalStatus'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteReversalStatus, 'Y') = 'N')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = '0'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @ReversalStatusID
		  AND IMWE.UploadVal IS NULL
		end
   
	   select @JCTransTypeID = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue 
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'JCTransType'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteReversalStatus, 'Y') = 'N')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = 'JC'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @JCTransTypeID
		  AND IMWE.UploadVal IS NULL
		end

   

	-- issue #134510
	   select @Source = DDUD.Identifier, @defaultvalue = IMTD.DefaultValue    
	   From dbo.IMTD 
		join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
		join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
	   Where IMTD.ImportTemplate=@ImportTemplate AND DDUD.ColumnName = 'Source'
	   if @@rowcount <> 0 and @defaultvalue = '[Bidtek]' AND (ISNULL(@OverwriteReversalStatus, 'Y') = 'N')
		begin
		  UPDATE dbo.IMWE
		  SET IMWE.UploadVal = 'JC CostAdj'
		  where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.Identifier = @Source
		end


	   if exists(select 1
		   From dbo.IMTD 
			join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
			join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
			Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'PhaseGroup'
	   ) select @ynphasegroup ='Y'
   
	   if exists(select 1
		   From dbo.IMTD 
			join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
			join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
		   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'ToJCCo'
	   ) select @ynToJCCo ='Y'
   
	   if exists(select 1
		   From dbo.IMTD 
			join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
			join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
		   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'GLCo'
	   ) select @ynglco ='Y'
   
	   if exists(select 1
		   From dbo.IMTD 
			join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
			join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
		   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'GLTransAcct'
	   ) select @yngltransacct ='Y'
   
	   if exists(select 1
		   From dbo.IMTD 
			join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
			join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
		   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'UM'
	   )select @ynum ='Y'
   

		  if exists(select 1
		   From dbo.IMTD 
			join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
			join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
		   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'TransType'
	   ) select @ynTransType ='Y'

		  if exists(select 1
		   From dbo.IMTD 
			join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
			join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
		   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'ActualDate'
	   ) select @ynActualDate ='Y'
   
	   declare WorkEditCursor CURSOR LOCAL FAST_FORWARD for
	   select IMWE.RecordSeq, IMWE.Identifier, DDUD.TableName, DDUD.ColumnName, IMWE.UploadVal
		   From dbo.IMWE
			   inner join dbo.DDUD on IMWE.Identifier = DDUD.Identifier and DDUD.Form = IMWE.Form
		   where IMWE.ImportId = @ImportId and IMWE.ImportTemplate = @ImportTemplate and IMWE.Form = @Form
		   Order by IMWE.RecordSeq, IMWE.Identifier
   
	   open WorkEditCursor
	   -- set open cursor flag
	   --#142350 removing @importid
		DECLARE @Recseq int,
				@Tablename varchar(20),
				@Column varchar(30),
				@Uploadval varchar(60),
				@Ident int,
				@Identifier int
   
	   declare @currrecseq int, 
			   @complete int, @counter int
   
	   declare @Co bCompany, 
   		@ToJCCo bCompany, @Job bJob, @PhaseGroup bGroup, @Phase bPhase, @CostType bJCCType,
   		@JCTransType varchar(2), @GLCo bCompany, @GLTransAcct bGLAcct,
   		@UM bUM, @ICCompany bCompany
   
	   declare @ctdesc varchar(60),@trackhours bYN, @costtypeout bJCCType, @retainpct bPct
   
   
	   fetch next from WorkEditCursor into @Recseq, @Ident, @Tablename, @Column, @Uploadval

 
	   select @currrecseq = @Recseq, @complete = 0, @counter = 1
   
	   -- while cursor is not empty
	   while @complete = 0
   
	   begin
   
		 if @@fetch_status <> 0
		   select @Recseq = -1
   
		   --if rec sequence = current rec sequence flag
		 if @Recseq = @currrecseq
		   begin
   
		   If @Column='Co' and  [dbo].[vfIsNumeric](@Uploadval) =1 select @Co = Convert( int, @Uploadval) 
   		
		-- issue #134510
   		If @Column='Source' select @Source = @Uploadval
		If @Column='ToJCCo' select @ToJCCo = @Uploadval
   		If @Column='Job' select @Job = @Uploadval
   		If @Column='PhaseGroup' and [dbo].[vfIsNumeric](@Uploadval) = 1 select @PhaseGroup = @Uploadval
   		If @Column='Phase' select @Phase = @Uploadval
   		If @Column='CostType' and [dbo].[vfIsNumeric](@Uploadval) = 1 select @CostType = @Uploadval
		If @Column='JCTransType' select @JCTransType = @Uploadval
   		If @Column='GLCo' and [dbo].[vfIsNumeric](@Uploadval) =1 select @GLCo = Convert( int, @Uploadval)
   		If @Column='GLTransAcct' select @GLTransAcct = @Uploadval
   		If @Column='UM' select @UM = @Uploadval
		IF @Column='PhaseGroup' 
			IF @Uploadval IS NULL
				SET @IsPhaseGroupEmpty = 'Y'
			ELSE
				SET @IsPhaseGroupEmpty = 'N'
		IF @Column='GLCo' 
			IF @Uploadval IS NULL
				SET @IsGLCoEmpty = 'Y'
			ELSE
				SET @IsGLCoEmpty = 'N'
		IF @Column='TransType'
			IF @Uploadval IS NULL
				SET @IsTransTypeEmpty = 'Y'
			ELSE
				SET @IsTransTypeEmpty = 'N'
		IF @Column='UM' 
			IF @Uploadval IS NULL
				SET @IsUMEmpty = 'Y'
			ELSE
				SET @IsUMEmpty = 'N'
		IF @Column='ToJCCo' 
			IF @Uploadval IS NULL
				SET @IsToJCCoEmpty = 'Y'
			ELSE
				SET @IsToJCCoEmpty = 'N'
		IF @Column='ActualDate' 
			IF @Uploadval IS NULL
				SET @IsActualDateEmpty = 'Y'
			ELSE
				SET @IsActualDateEmpty = 'N'
		IF @Column='GLTransAcct' 
			IF @Uploadval IS NULL
				SET @IsGLTransAcctEmpty = 'Y'
			ELSE
				SET @IsGLTransAcctEmpty = 'N'
   
				  --fetch next record
   
			   if @@fetch_status <> 0
				 select @complete = 1
   
			   fetch next from WorkEditCursor into @Recseq, @Ident, @Tablename, @Column, @Uploadval
   
		   end
   
		 else
   
		   begin
   
			--Fix for intercompany trans if @IsToJCCoEmpty = 'N' we need to use ToJCCo not Co for validating

			IF @IsToJCCoEmpty = 'N' and @JCTransType = 'IC'
				set @ICCompany = @ToJCCo
			ELSE
				set @ICCompany = @Co
   
		   If @ynToJCCo ='Y' and @Co is not null and @Co <> '' AND (ISNULL(@OverwriteToJCCo, 'Y') = 'Y' OR ISNULL(@IsToJCCoEmpty, 'Y') = 'Y')
    			 begin
   
					select @Identifier = DDUD.Identifier
					   From dbo.IMTD 
						join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
						join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
					Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'ToJCCo'

					UPDATE dbo.IMWE
					SET IMWE.UploadVal = @ICCompany
					where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.RecordSeq=@currrecseq and IMWE.Identifier = @Identifier
				end

			If @ynTransType = 'Y' AND (ISNULL(@OverwriteTransType, 'Y') = 'Y' OR ISNULL(@IsTransTypeEmpty, 'Y') = 'Y') 
				begin
					UPDATE dbo.IMWE
					SET IMWE.UploadVal = 'A'
					where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.RecordSeq=@currrecseq and IMWE.Identifier = @TransTypeID
				end

   
		   If @ynphasegroup ='Y' and @Co is not null and @Co <> '' AND (ISNULL(@OverwritePhaseGroup, 'Y') = 'Y' OR ISNULL(@IsPhaseGroupEmpty, 'Y') = 'Y')
    			 begin
				exec @rcode = dbo.bspJCPhaseGrpGet @ICCompany, @PhaseGroup output, @desc output
   
      			 select @Identifier = DDUD.Identifier
					   From dbo.IMTD 
						join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
						join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
				Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'PhaseGroup'
   
				UPDATE dbo.IMWE
   			 SET IMWE.UploadVal = @PhaseGroup
   			 where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.RecordSeq=@currrecseq and IMWE.Identifier = @Identifier

			   end

   
			If @ynglco ='Y' and @Co is not null and @Co <> '' AND (ISNULL(@OverwriteGLCo, 'Y') = 'Y' OR ISNULL(@IsGLCoEmpty, 'Y') = 'Y')
    			 begin
				  exec @rcode = dbo.bspJCGLCoGet @ICCompany, @GLCo output, @desc output
   
        		   select @Identifier = DDUD.Identifier
					   From dbo.IMTD 
						join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
						join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
				  Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'GLCo'
   
				  UPDATE dbo.IMWE
      			   SET IMWE.UploadVal = @GLCo
   			   where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.RecordSeq=@currrecseq and IMWE.Identifier = @Identifier
				end


  
			If @yngltransacct ='Y' and @Co is not null and @Co <> '' AND (ISNULL(@OverwriteGLTransAcct, 'Y') = 'Y' OR ISNULL(@IsGLTransAcctEmpty, 'Y') = 'Y')
    			  begin
				   exec @rcode = dbo.bspJCCAGlacctDflt @ICCompany, @Job, @PhaseGroup, @Phase, @CostType, 'N', @GLTransAcct output, @desc output
   
         			select @Identifier = DDUD.Identifier
					   From dbo.IMTD 
						join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
						join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
				   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'GLTransAcct'
   
				   UPDATE dbo.IMWE
   				SET IMWE.UploadVal = @GLTransAcct
   				where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.RecordSeq=@currrecseq and IMWE.Identifier = @Identifier
				 end


   
			If @ynum ='Y' and @Co is not null and @Co <> ''and @Job is not null and @Job <> '' and @Phase is not null and @Phase <> ''  AND (ISNULL(@OverwriteUM, 'Y') = 'Y' OR ISNULL(@IsUMEmpty, 'Y') = 'Y')
    			begin
				   exec @rcode = dbo.bspJCVCOSTTYPEWithHrs @ICCompany, @Job, @PhaseGroup, @Phase, @CostType, 'N', @ctdesc output, @UM output, @trackhours output, @costtypeout output, @retainpct output, @desc output
   
         			select @Identifier = DDUD.Identifier
					   From dbo.IMTD 
						join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
						join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
				   Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]' AND DDUD.ColumnName = 'UM'
   
				   UPDATE dbo.IMWE
   				SET IMWE.UploadVal = @UM
   				where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.RecordSeq=@currrecseq and IMWE.Identifier = @Identifier
			   end


		-- Phase
			UPDATE IMWE SET UploadVal	= Viewpoint.dbo.bfMuliPartFormat(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(IMWE.ImportedVal, '.', ''), '-', ''), CHAR(13), ''), CHAR(10), ''), CHAR(9), ''), DDDT.InputMask)
			FROM Viewpoint.dbo.bIMWE IMWE
				JOIN Viewpoint.dbo.vDDDTc DDDT
					ON	DDDT.Datatype = 'bPhase'
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @rectype
				AND IMWE.RecordSeq		= @Recseq
				AND IMWE.Identifier		= 80			-- Phase
   
				   select @currrecseq = @Recseq
				   select @counter = @counter + 1
   
			   END
 
 			If @ynActualDate ='Y' AND (ISNULL(@OverwriteActualDate, 'Y') = 'Y' OR ISNULL(@IsActualDateEmpty, 'Y') = 'Y')
				BEGIN                
         		select @Identifier = DDUD.Identifier
				From dbo.IMTD 
				join dbo.IMTR on IMTR.ImportTemplate = IMTD.ImportTemplate and IMTR.RecordType=IMTD.RecordType
				join dbo.DDUD on DDUD.Form=IMTR.Form and DDUD.Identifier=IMTD.Identifier
				Where IMTD.ImportTemplate=@ImportTemplate AND IMTD.DefaultValue = '[Bidtek]'AND DDUD.ColumnName = 'ActualDate'
   
				UPDATE dbo.IMWE
   				SET IMWE.UploadVal = convert(varchar(20), dbo.vfDateOnly(),101)
   				where IMWE.ImportTemplate=@ImportTemplate and IMWE.ImportId=@ImportId and IMWE.RecordSeq=@currrecseq and IMWE.Identifier = @Identifier
				END             

	   end
      
	   close WorkEditCursor
	   deallocate WorkEditCursor
   
	   bspexit:
		   select @msg = isnull(@desc,'Job Cost Detail') + char(13) + char(10) + '[bspBidtekDefaultJCCB]'
   
		   return @rcode

END

GRANT EXECUTE ON OBJECT::dbo.[cspBIG_IMBidtekDefaultsJCCB] TO VCSUsers
