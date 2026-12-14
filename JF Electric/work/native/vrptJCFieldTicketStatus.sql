
CREATE PROCEDURE [dbo].[vrptJCFieldTicketStatus]
(
	@JCCo bCompany,
	@Contracts varchar(255),
	@Statuses varchar(255),
	@DateCreatedFrom bDate,
	@DateCreatedTo bDate,
	@CostDateFrom bDate,
	@CostDateTo bDate
)
AS
BEGIN
	SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

	/***************************************************************************************
	*
	*	[vrptJCFieldTicketStatus] - Feeds the JC Field Ticket Status report
	*
	*	Date		Author					Notes
	*	-----------	-----------------------	-----------------------------------------------
	*	03/12/2021	Aaron Rose				Initial Version
	*
	***************************************************************************************/

	DECLARE @ContractsTable TABLE ( [Contract] bContract );

	IF COALESCE(@Contracts, '') <> ''
	BEGIN
		INSERT INTO @ContractsTable
		SELECT StringValue
		FROM dbo.vfSplit(@Contracts, ',')
	END
	ELSE
	BEGIN
		SET @Contracts = NULL;
	END

	DECLARE @StatusesTable TABLE ( [Status] char(1) );

	IF COALESCE(@Statuses, '') <> ''
	BEGIN
		INSERT INTO @StatusesTable
		SELECT StringValue
		FROM dbo.vfSplit(@Statuses, ',')
	END
	ELSE
	BEGIN
		SET @Statuses = NULL;
	END;

	WITH cte_CostData
	AS
	(
		SELECT JCFTKeyID,
			SUM(CASE WHEN ActualDate BETWEEN @CostDateFrom AND @CostDateTo THEN ActualCost ELSE 0 END) AS Period_Costs,
			SUM(ActualCost) AS LTD_Costs
		FROM dbo.bJCCD
		GROUP BY JCFTKeyID
	)
	SELECT ft.KeyID as JCFTKeyID,
		ft.[Contract],
		c.[Description] AS Contract_Desc,
		ft.FieldTicket,
		ft.[Status],
		ft.DateCreated,
		ft.[Description],
		ft.CustomerPO,
		ft.OwnerJobNo,
		ft.OrderedBy,
		ft.ApprovedBy,
		ft.DateApproved,
		COALESCE(cd.Period_Costs, 0) AS Period_Costs,
		COALESCE(cd.LTD_Costs, 0) AS  LTD_Costs,
		ft.UniqueAttchID,
		co.[Name] as Company_Name,
		ft.TicketApprovedBy,
		ft.TicketDateApproved
	FROM dbo.JCFT ft
	LEFT JOIN cte_CostData cd
		ON cd.JCFTKeyID = ft.KeyID
	LEFT JOIN dbo.JCCM c
		ON c.JCCo = ft.JCCo
		AND c.[Contract] = ft.[Contract]
	LEFT JOIN dbo.HQCO co
		ON ft.JCCo = co.HQCo
	WHERE ft.JCCo = @JCCo
		AND (@Contracts IS NULL
			OR ft.[Contract] IN (SELECT [Contract] from @ContractsTable))
		AND (@Statuses IS NULL
			OR ft.[Status] IN (SELECT [Status] from @StatusesTable))
		AND CONVERT(DATE, ft.DateCreated) BETWEEN CONVERT(DATE, @DateCreatedFrom) AND CONVERT(DATE, @DateCreatedTo)
	
END


