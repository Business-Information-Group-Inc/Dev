USE [Viewpoint]
GO

SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROCEDURE dbo.cspADP_MakeFile
/****************************************************************************************************
    Project:    ADP Data Export
    Author:     Jake Fisher, Business Information Group

    Purpose:    Compile necessary JC Phase data to generate file for ADP Upload

    Parameters:

    Requirements:

    Change Log:

        20260515    BIG Jake Fisher Initial Development
****************************************************************************************************/
AS

BEGIN TRY

    SET NOCOUNT ON;

    DECLARE   @ErrSeverity     INT             = 0
            , @ErrState        INT             = 0
            , @ErrMsg          VARCHAR(MAX)    = '';

    -- #HQMA
        IF OBJECT_ID('tempdb..#HQMA') IS NOT NULL DROP TABLE #HQMA;
          
        SELECT DISTINCT
              JCCo      = LTRIM(RTRIM(SUBSTRING(HQMA.KeyString, CHARINDEX('JCCo:',   HQMA.KeyString) + LEN('JCCo:'),  CHARINDEX('Job:', HQMA.KeyString) - CHARINDEX('JCCo:', HQMA.KeyString) - LEN('JCCo:'))))
            , Job       = dbo.bfMuliPartFormat(LTRIM(RTRIM(SUBSTRING(HQMA.KeyString, CHARINDEX('Job:',    HQMA.KeyString) + LEN('Job:'),   CHARINDEX('Phase:', HQMA.KeyString) - CHARINDEX('Job:', HQMA.KeyString) - LEN('Job:')))),DDDT_Job.InputMask)
            , Phase     = dbo.bfMuliPartFormat(LTRIM(RTRIM(SUBSTRING(HQMA.KeyString, CHARINDEX('Phase:',  HQMA.KeyString) + LEN('Phase:'), LEN(HQMA.KeyString)))), DDDT_Phase.InputMask)
        INTO #HQMA
        FROM dbo.bHQMA HQMA
            JOIN vDDDTc DDDT_Phase
                ON  DDDT_Phase.Datatype = 'bPhase'
            JOIN vDDDTc DDDT_Job
                ON  DDDT_Job.Datatype = 'bJob'
        WHERE HQMA.TableName = 'bJCJP'
            AND HQMA.[DateTime] >= DATEADD(DAY, -30, GETDATE())
            AND(HQMA.RecType = 'A' OR  (HQMA.RecType = 'C' AND HQMA.FieldName = 'Description'))

    -- #JCJP
        IF OBJECT_ID('tempdb..#JCJP') IS NOT NULL DROP TABLE #JCJP;

        SELECT    JCCo          = HQMA.JCCo
                , Job           = HQMA.Job
                , Phase         = HQMA.Phase
                , PhaseDesc     = ISNULL(JCJP.Description,'')
                , ADPPhase      = dbo.bfMuliPartFormat(REPLACE(REPLACE(REPLACE(JCJP.Phase, CHAR(13), ''), CHAR(10), ''), CHAR(9), ''),'4R-2R.2R-4R-3R')
        INTO #JCJP
        FROM #HQMA HQMA
            JOIN Viewpoint.dbo.bJCJP JCJP
                ON  HQMA.JCCo       = JCJP.JCCo
                AND HQMA.Job        = JCJP.Job
                AND HQMA.Phase      = JCJP.Phase
            JOIN Viewpoint.dbo.bJCJM JCJM
                ON  JCJP.JCCo = JCJM.JCCo
                AND JCJP.Job  = JCJM.Job
            JOIN Viewpoint.dbo.bJCCO JCCO
                ON  JCJP.JCCo   = JCCO.JCCo
        WHERE   JCCO.udADPYN    = 'Y'
            AND JCJM.JobStatus  < 3
            AND JCJP.ActiveYN   = 'Y'
            AND JCJP.Phase      NOT LIKE '% %'
            AND EXISTS          (SELECT 1 FROM dbo.bJCCH JCCH WHERE JCJP.PhaseGroup = JCCH.PhaseGroup AND JCJP.Phase = JCCH.Phase AND JCCH.CostType = 1)

    -- #JCCO
        IF OBJECT_ID('tempdb..#JCCO') IS NOT NULL DROP TABLE #JCCO;

        SELECT DISTINCT
              FileType  = 'Companies'
            , Co        = JCJP.JCCo
            , CoName    = HQCO.Name
        INTO #JCCO
        FROM #JCJP JCJP
        	JOIN bHQCO HQCO
        		ON	JCJP.JCCo	= HQCO.HQCo        

    -- #JCJM
        IF OBJECT_ID('tempdb..#JCJM') IS NOT NULL DROP TABLE #JCJM;

        SELECT DISTINCT
              FileType  = 'Projects'
            , Job       = JCJP.Job  
            , JobName   = ISNULL(JCJM.Description,'')
        INTO #JCJM
        FROM #JCJP JCJP
            JOIN bJCJM JCJM
                ON  JCJP.JCCo  = JCJM.JCCo
                AND JCJP.Job   = JCJM.Job

    -- #JCPM
        IF OBJECT_ID('tempdb..#JCPM') IS NOT NULL DROP TABLE #JCPM;
        
        SELECT DISTINCT 
              FileType  = 'Phases'
            , Phase     = JCJP.ADPPhase
            , PhaseDesc = JCJP.PhaseDesc
        INTO #JCPM
        FROM #JCJP JCJP

    -- #JCJMCO
        IF OBJECT_ID('tempdb..#JCJMCO') IS NOT NULL DROP TABLE #JCJMCO;

        SELECT DISTINCT
              FileType  = 'CRJobCo'
            , Job       = JCJP.Job
            , JCCo      = JCJP.JCCo
        INTO #JCJMCO
        FROM #JCJP JCJP

    -- #JCJMCO
        IF OBJECT_ID('tempdb..#JCJMJP') IS NOT NULL DROP TABLE #JCJMJP;
        
        SELECT    FileType  = 'CRPhaseJob'
                , ADPPhase  = JCJP.ADPPhase
                , Job       = JCJP.Job
        INTO #JCJMJP
        FROM #JCJP JCJP

    -- #ADPPhasesFile
        IF OBJECT_ID('dbo.ctADPPhasesFile') IS NOT NULL DROP TABLE dbo.ctADPPhasesFile;

        CREATE TABLE dbo.ctADPPhasesFile
        	( [Data]		NVARCHAR(MAX)
        	, FileType		VARCHAR(100)
            , SortOrder     INT
            , RecOrder      INT)

    -- Final
            INSERT INTO dbo.ctADPPhasesFile
                ( FileType, [Data], SortOrder, RecOrder)

            SELECT    FileType
                    , [Data]        = '"' + COALESCE(CAST(Co AS VARCHAR),'') + '",' 
                                    + '"' + REPLACE(REPLACE(REPLACE(COALESCE(CoName,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '"'
                    , SortOrder     = 1
                    , RecOrder      = ROW_NUMBER() OVER(ORDER BY Co)
            FROM #JCCO 
            
            UNION ALL
            
            SELECT    FileType
                    , [Data]        = '"' + REPLACE(REPLACE(REPLACE(COALESCE(Job,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '",' 
                                    + '"' + REPLACE(REPLACE(REPLACE(COALESCE(JobName,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '"'
                    , SortOrder     = 2
                    , RecOrder      = ROW_NUMBER() OVER(ORDER BY Job)
            FROM #JCJM 
            
            UNION ALL
            
            SELECT    FileType
                    , [Data]        = '"' + REPLACE(REPLACE(REPLACE(COALESCE(Phase,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '",' 
                                    + '"' + REPLACE(REPLACE(REPLACE(COALESCE(PhaseDesc,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '"'
                    , SortOrder     = 3
                    , RecOrder      = ROW_NUMBER() OVER(ORDER BY Phase)
            FROM #JCPM 
            
            UNION ALL
            
            SELECT    FileType
                    , [Data]        = '"' + 'Project' + '",' 
                                    + '"' + REPLACE(REPLACE(REPLACE(COALESCE(Job,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '",'
                                    + '"' + COALESCE(CAST(JCCo AS VARCHAR),'') + '"'
                    , SortOrder     = 4
                    , RecOrder      = ROW_NUMBER() OVER(ORDER BY Job, JCCo)
            FROM #JCJMCO
            
            UNION ALL
            
            SELECT    FileType
                    , [Data]        = '"' + 'Phase' + '",' 
                                    + '"' + REPLACE(REPLACE(REPLACE(COALESCE(ADPPhase,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '",'
                                    + '"' + REPLACE(REPLACE(REPLACE(COALESCE(Job,''), CHAR(13), ''), CHAR(10), ''), CHAR(9), '') + '"'
                    , SortOrder     = 5
                    , RecOrder      = ROW_NUMBER() OVER(ORDER BY Job, ADPPhase)
            FROM #JCJMJP;

END TRY

BEGIN CATCH

    SELECT  @ErrSeverity = ERROR_SEVERITY()
          , @ErrState    = ERROR_STATE()
          , @ErrMsg      = ERROR_MESSAGE();

    SELECT  MessageDateTime = GETDATE()
          , MessageText     = @ErrMsg
          , MessageSource   = 'ADP Export(ADP_MakeFile)'
          , MessageType     = 'E';

    RAISERROR (@ErrMsg, @ErrSeverity, @ErrState);

END CATCH;
GO

