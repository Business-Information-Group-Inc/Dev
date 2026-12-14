CREATE PROCEDURE [dbo].[vspJCContractCostList]
    /*******************************************************************************
    * CREATED BY: Eric Vaterlaus  VSTS-260345
    * MODIFIED BY:
    * 
    * DESCRIPTION: Provides a list of all billable costs associated with a Contract for the Field Ticket Add Costs form.
	*
    * Inputs:
    * 	@JCCo			JC Company
    * 	@Contract		Contract
    * 	@Statuses		A string of Ticket status characters to include when the cost has a ticket
    *
    * Output:	
    *	@msg			Error message	
    *
    * Return code:
    *	@rcode			0 = success, 1 = failure
    *
    ********************************************************************************/
(@JCCo bCompany, @Contract bContract, @Statuses varchar(5), @Mth bMonth, @Type char(2), @IncludeTicketedCosts bYN)

AS
BEGIN
   SET NOCOUNT ON      

   DECLARE @rcode INT = 0;

   BEGIN TRY
		SELECT 'False' [Include], c.JCCo, SUBSTRING(CONVERT(varchar, c.Mth, 1),1,2)+'/'+SUBSTRING(CONVERT(varchar, c.Mth, 1),7,2) Mth, c.BatchId, c.CostTrans, jm.[Contract], c.Job, c.PhaseGroup, c.Phase, c.CostType, CONVERT(VARCHAR, c.PostedDate, 1) PostedDate, CONVERT(VARCHAR, c.ActualDate, 1) ActualDate, c.JCTransType, c.Source, c.Description, c.ActualCost
		, c.JCFTKeyID, JCFT.FieldTicket, JCFT.Description as [TicketDesc], c.KeyID
		FROM dbo.bJCCD c with (nolock)
		INNER JOIN dbo.bJCJM jm with (nolock) on jm.JCCo = c.JCCo  AND jm.Job = c.Job
		INNER JOIN dbo.bJCCM cm with (nolock) ON jm.JCCo = cm.JCCo AND jm.[Contract]  = cm.Contract
 		INNER JOIN dbo.bJBTM t with (nolock) on t.JBCo = cm.JCCo and t.Template = cm.JBTemplate
		LEFT JOIN dbo.JCFT with (nolock) ON JCFT.KeyID = c.JCFTKeyID
		WHERE jm.JCCo = @JCCo AND jm.Contract =  @Contract 
		AND c.Mth = ISNULL(@Mth, dbo.vfFirstDayOfMonth(GETDATE()))
		AND c.JCTransType = ISNULL(@Type, c.JCTransType)
		AND ISNULL(c.JBBillStatus,0)=0
		AND (@Statuses IS NULL OR NOT CHARINDEX(ISNULL(JCFT.Status,'O'), @Statuses) = 0)
		AND ((@IncludeTicketedCosts = 'Y' AND c.JCFTKeyID IS NOT NULL) OR (@IncludeTicketedCosts = 'N' AND c.JCFTKeyID IS NULL))
		AND c.Source IN ('AP Entry', 'JC CostAdj', 'EMRev', 'PR Entry', 'JC MatUse', 'MS Tickets', 'IN MatlOrd', 
					'AR Receipt', 'SM WorkOrd',CASE t.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' END)
		ORDER BY Mth, Job, Source, ActualDate
	END TRY
	BEGIN CATCH
		SELECT @rcode = 1
	END CATCH
END

