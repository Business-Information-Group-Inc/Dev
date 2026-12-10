USE [Viewpoint]
GO

SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

IF OBJECT_ID('dbo.cvBIG_ADPEmployeeImportCompare','V') IS NOT NULL
    DROP VIEW dbo.cvBIG_ADPEmployeeImportCompare
GO

CREATE VIEW dbo.cvBIG_ADPEmployeeImportCompare
/*********************************************************************************************
Project:    ADP Employee Import
Author:     Jake Fisher, Business Information Group

Purpose:    Crystal Report view for ADP Employee Import comparison.

            Returns one row per employee field and compares the imported value from
            IMWEDetail to the existing value in bPREH.

            Crystal Report parameters should filter the view by:
                ImportId
                PRCo
                Employee
                ChangedFieldYN
                ErrorMsg

            This view replaces cspBIG_ADPEmployeeImportCompare.

Change Log:
    20260914    JF    Converted stored procedure to Crystal Report view.
*********************************************************************************************/
AS

WITH ImportTemplateFields AS
(
    SELECT DISTINCT
          ImportTemplate    = IMTD.ImportTemplate
        , Form              = DDUD.Form
        , RecordType        = IMTD.RecordType
        , Identifier        = ISNULL(IMTD.Identifier,0)
        , ColumnName        = DDUD.ColumnName
        , ColumnDesc        = DDUD.Description
        , BaseType          = ST.name
    FROM IMTD
        LEFT JOIN IMTH WITH (NOLOCK)
            ON  IMTH.ImportTemplate = IMTD.ImportTemplate
        LEFT JOIN IMTR WITH (NOLOCK)
            ON  IMTR.RecordType      = IMTD.RecordType
            AND IMTR.ImportTemplate  = IMTD.ImportTemplate
        LEFT JOIN DDUD WITH (NOLOCK)
            ON  DDUD.Form            = IMTR.Form
            AND IMTD.Identifier      = DDUD.Identifier
        LEFT JOIN sys.objects SO
            ON  DDUD.TableName       = SO.name
        LEFT JOIN sys.columns SC
            ON  SO.object_id         = SC.object_id
            AND SC.name              = DDUD.ColumnName
        LEFT JOIN sys.types ST
            ON  SC.system_type_id    = ST.system_type_id
            AND ST.user_type_id      = ST.system_type_id
    WHERE IMTD.ImportTemplate = 'ADPEmpl'
        AND (IMTD.UpdateValueYN = 'Y' OR IMTD.UpdateKeyYN = 'Y')
),
IMWE AS
(
    SELECT
          IMWE.ImportTemplate
        , IMWE.ImportId
        , IMWE.RecordType
        , IMWE.Form
        , IMWE.RecordSeq
        , IMWE.Identifier
        , ITF.ColumnName
        , ITF.ColumnDesc
        , ITF.BaseType
        , UploadVal = CONVERT(NVARCHAR(MAX),IMWE.UploadVal)
    FROM IMWEDetail IMWE
        JOIN ImportTemplateFields ITF
            ON  IMWE.ImportTemplate = ITF.ImportTemplate
            AND IMWE.RecordType     = ITF.RecordType
            AND IMWE.Form           = ITF.Form
            AND IMWE.Identifier     = ITF.Identifier
),
FieldValues AS
(
    SELECT
          ImportTemplate
        , ImportId
        , Form
        , RecordSeq
        , ColumnName
        , UploadVal = MAX(UploadVal)
    FROM IMWE
    WHERE ColumnName IS NOT NULL
    GROUP BY ImportTemplate, ImportId, Form, RecordSeq, ColumnName
),
FieldMetaRanked AS
(
    SELECT
          ImportTemplate
        , ImportId
        , Form
        , RecordSeq
        , ColumnName
        , Identifier
        , ColumnDesc
        , BaseType
        , RowNum = ROW_NUMBER() OVER
            (
                PARTITION BY ImportTemplate, ImportId, Form, RecordSeq, ColumnName
                ORDER BY CASE WHEN Identifier = 0 THEN 0 ELSE 1 END, Identifier
            )
    FROM IMWE
    WHERE ColumnName IS NOT NULL
),
Fields AS
(
    SELECT
          V.ImportTemplate
        , V.ImportId
        , V.Form
        , V.RecordSeq
        , M.Identifier
        , V.ColumnName
        , M.ColumnDesc
        , M.BaseType
        , V.UploadVal
    FROM FieldValues V
        JOIN FieldMetaRanked M
            ON  V.ImportTemplate = M.ImportTemplate
            AND V.ImportId       = M.ImportId
            AND V.Form           = M.Form
            AND V.RecordSeq      = M.RecordSeq
            AND V.ColumnName     = M.ColumnName
            AND M.RowNum         = 1
),
RecordKeys AS
(
    SELECT
          ImportTemplate
        , ImportId
        , Form
        , RecordSeq
        , PRCo      = TRY_CONVERT(INT,MAX(CASE WHEN ColumnName = 'PRCo' THEN UploadVal END))
        , Employee  = TRY_CONVERT(INT,MAX(CASE WHEN ColumnName = 'Employee' THEN UploadVal END))
    FROM Fields
    GROUP BY ImportTemplate, ImportId, Form, RecordSeq
),
Results AS
(
    SELECT
          F.ImportId
        , F.ImportTemplate
        , F.Form
        , F.RecordSeq
        , K.PRCo
        , K.Employee
        , F.Identifier
        , F.ColumnName
        , F.ColumnDesc
        , OldValue =
            ISNULL
            (
                CASE
                    WHEN F.BaseType IN ('date','datetime','datetime2','smalldatetime')
                        THEN CONVERT(NVARCHAR(10),TRY_CONVERT(DATETIME,PREHXML.PREHValue),101)
                    ELSE PREHXML.PREHValue
                END
            ,'')
        , NewValue =
            ISNULL
            (
                CASE
                    WHEN F.BaseType IN ('date','datetime','datetime2','smalldatetime')
                        THEN CONVERT(NVARCHAR(10),TRY_CONVERT(DATETIME,F.UploadVal),101)
                    ELSE F.UploadVal
                END
            ,'')
        , ChangedFieldYN =
            CASE
                WHEN ISNULL
                    (
                        CASE
                            WHEN F.BaseType IN ('date','datetime','datetime2','smalldatetime')
                                THEN CONVERT(NVARCHAR(10),TRY_CONVERT(DATETIME,PREHXML.PREHValue),101)
                            ELSE PREHXML.PREHValue
                        END
                    ,'')
                    <>
                    ISNULL
                    (
                        CASE
                            WHEN F.BaseType IN ('date','datetime','datetime2','smalldatetime')
                                THEN CONVERT(NVARCHAR(10),TRY_CONVERT(DATETIME,F.UploadVal),101)
                            ELSE F.UploadVal
                        END
                    ,'')
                    THEN 'Y'
                ELSE 'N'
              END
        , NewEmployeeYN = CASE WHEN PREH.PRCo IS NULL THEN 'Y' ELSE 'N' END
    FROM Fields F
        JOIN RecordKeys K
            ON  F.ImportTemplate = K.ImportTemplate
            AND F.ImportId       = K.ImportId
            AND F.Form           = K.Form
            AND F.RecordSeq      = K.RecordSeq
        LEFT JOIN dbo.bPREH PREH WITH (NOLOCK)
            ON  PREH.PRCo        = K.PRCo
            AND PREH.Employee    = K.Employee
        OUTER APPLY
        (
            SELECT PREHXml =
                (
                    SELECT PREH.*
                    FOR XML PATH('PREH'), TYPE, ELEMENTS XSINIL, BINARY BASE64
                )
        ) X
        OUTER APPLY
        (
            SELECT PREHValue =
                X.PREHXml.value
                (
                    '(/PREH/*[local-name(.)=sql:column("F.ColumnName")]/text())[1]'
                  , 'nvarchar(4000)'
                )
        ) PREHXML
    WHERE EXISTS
        (
            SELECT 1
            FROM sys.columns C
            WHERE C.object_id = OBJECT_ID('dbo.bPREH')
                AND C.name = F.ColumnName
        )
),
ValidationUpdated AS
(
    SELECT DISTINCT
          ImportId
        , ImportTemplate
        , Form
        , RecordSeq
        , ColumnName
    FROM Results
),
ValidationSource AS
(
    SELECT
          R.ImportId
        , R.ImportTemplate
        , R.Form
        , R.RecordSeq
        , R.PRCo
        , R.Employee
        , ExistingKeyID = PREH.KeyID
        , ActionType    = CASE WHEN PREH.KeyID IS NULL THEN 'INSERT' ELSE 'UPDATE' END
        , SortName                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'SortName' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'SortName' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[SortName]))
                              END
        , Country                   = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Country' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Country' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Country]))
                              END
        , State                     = CASE WHEN MAX(CASE WHEN R.ColumnName = 'State' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'State' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[State]))
                              END
        , EmailPAYGSumYN            = CASE WHEN MAX(CASE WHEN R.ColumnName = 'EmailPAYGSumYN' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'EmailPAYGSumYN' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[EmailPAYGSumYN]))
                              END
        , Email1095CYN              = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Email1095CYN' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Email1095CYN' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Email1095CYN]))
                              END
        , EmailW2YN                 = CASE WHEN MAX(CASE WHEN R.ColumnName = 'EmailW2YN' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'EmailW2YN' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[EmailW2YN]))
                              END
        , EmailT4YN                 = CASE WHEN MAX(CASE WHEN R.ColumnName = 'EmailT4YN' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'EmailT4YN' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[EmailT4YN]))
                              END
        , SSN                       = CASE WHEN MAX(CASE WHEN R.ColumnName = 'SSN' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'SSN' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[SSN]))
                              END
        , Race                      = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Race' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Race' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Race]))
                              END
        , PRGroup                   = CASE WHEN MAX(CASE WHEN R.ColumnName = 'PRGroup' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'PRGroup' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[PRGroup]))
                              END
        , PRDept                    = CASE WHEN MAX(CASE WHEN R.ColumnName = 'PRDept' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'PRDept' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[PRDept]))
                              END
        , Craft                     = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Craft' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Craft' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Craft]))
                              END
        , Class                     = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Class' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Class' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Class]))
                              END
        , InsCode                   = CASE WHEN MAX(CASE WHEN R.ColumnName = 'InsCode' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'InsCode' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[InsCode]))
                              END
        , TaxState                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'TaxState' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'TaxState' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[TaxState]))
                              END
        , UnempState                = CASE WHEN MAX(CASE WHEN R.ColumnName = 'UnempState' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'UnempState' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[UnempState]))
                              END
        , InsState                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'InsState' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'InsState' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[InsState]))
                              END
        , LocalCode                 = CASE WHEN MAX(CASE WHEN R.ColumnName = 'LocalCode' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'LocalCode' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[LocalCode]))
                              END
        , WOTaxState                = CASE WHEN MAX(CASE WHEN R.ColumnName = 'WOTaxState' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'WOTaxState' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[WOTaxState]))
                              END
        , WOLocalCode               = CASE WHEN MAX(CASE WHEN R.ColumnName = 'WOLocalCode' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'WOLocalCode' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[WOLocalCode]))
                              END
        , GLCo                      = CASE WHEN MAX(CASE WHEN R.ColumnName = 'GLCo' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'GLCo' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[GLCo]))
                              END
        , JCCo                      = CASE WHEN MAX(CASE WHEN R.ColumnName = 'JCCo' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'JCCo' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[JCCo]))
                              END
        , Job                       = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Job' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Job' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Job]))
                              END
        , Crew                      = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Crew' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Crew' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Crew]))
                              END
        , EarnCode                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'EarnCode' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'EarnCode' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[EarnCode]))
                              END
        , OTSched                   = CASE WHEN MAX(CASE WHEN R.ColumnName = 'OTSched' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'OTSched' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[OTSched]))
                              END
        , OccupCat                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'OccupCat' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'OccupCat' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[OccupCat]))
                              END
        , DirDeposit                = CASE WHEN MAX(CASE WHEN R.ColumnName = 'DirDeposit' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'DirDeposit' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[DirDeposit]))
                              END
        , RoutingId                 = CASE WHEN MAX(CASE WHEN R.ColumnName = 'RoutingId' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'RoutingId' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[RoutingId]))
                              END
        , BankAcct                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'BankAcct' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'BankAcct' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[BankAcct]))
                              END
        , AcctType                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'AcctType' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'AcctType' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[AcctType]))
                              END
        , PayMethodDelivery         = CASE WHEN MAX(CASE WHEN R.ColumnName = 'PayMethodDelivery' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'PayMethodDelivery' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[PayMethodDelivery]))
                              END
        , Email                     = CASE WHEN MAX(CASE WHEN R.ColumnName = 'Email' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'Email' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[Email]))
                              END
        , SeparationReason          = CASE WHEN MAX(CASE WHEN R.ColumnName = 'SeparationReason' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'SeparationReason' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[SeparationReason]))
                              END
        , CAProgramAccount          = CASE WHEN MAX(CASE WHEN R.ColumnName = 'CAProgramAccount' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'CAProgramAccount' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[CAProgramAccount]))
                              END
        , TimesheetRevGroup         = CASE WHEN MAX(CASE WHEN R.ColumnName = 'TimesheetRevGroup' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'TimesheetRevGroup' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[TimesheetRevGroup]))
                              END
        , PAYGIncomeType            = CASE WHEN MAX(CASE WHEN R.ColumnName = 'PAYGIncomeType' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'PAYGIncomeType' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[PAYGIncomeType]))
                              END
        , IncomeStreamCountry       = CASE WHEN MAX(CASE WHEN R.ColumnName = 'IncomeStreamCountry' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'IncomeStreamCountry' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[IncomeStreamCountry]))
                              END
        , HireDate                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'HireDate' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'HireDate' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[HireDate]))
                              END
        , RecentRehireDate          = CASE WHEN MAX(CASE WHEN R.ColumnName = 'RecentRehireDate' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'RecentRehireDate' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[RecentRehireDate]))
                              END
        , TermDate                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'TermDate' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'TermDate' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[TermDate]))
                              END
        , APVendorGroup             = CASE WHEN MAX(CASE WHEN R.ColumnName = 'APVendorGroup' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'APVendorGroup' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[APVendorGroup]))
                              END
        , APVendor                  = CASE WHEN MAX(CASE WHEN R.ColumnName = 'APVendor' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'APVendor' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[APVendor]))
                              END
        , GenderIdentity            = CASE WHEN MAX(CASE WHEN R.ColumnName = 'GenderIdentity' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'GenderIdentity' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[GenderIdentity]))
                              END
        , GenderIdentityOther       = CASE WHEN MAX(CASE WHEN R.ColumnName = 'GenderIdentityOther' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'GenderIdentityOther' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[GenderIdentityOther]))
                              END
        , DentalBenefitsCode        = CASE WHEN MAX(CASE WHEN R.ColumnName = 'DentalBenefitsCode' THEN 1 ELSE 0 END) = 1
                                   THEN MAX(CASE WHEN R.ColumnName = 'DentalBenefitsCode' THEN R.NewValue END)
                                   ELSE MAX(CONVERT(NVARCHAR(4000),PREH.[DentalBenefitsCode]))
                              END
    FROM Results R
        LEFT JOIN dbo.bPREH PREH WITH (NOLOCK)
            ON  PREH.PRCo     = R.PRCo
            AND PREH.Employee = R.Employee
    GROUP BY
          R.ImportId
        , R.ImportTemplate
        , R.Form
        , R.RecordSeq
        , R.PRCo
        , R.Employee
        , PREH.KeyID

),
InsertValidationErrors AS
(
    SELECT V.ImportId, V.ImportTemplate, V.Form, V.RecordSeq, V.PRCo, V.Employee, V.ActionType
         , E.Validation, E.ColumnName, E.ErrorMessage
    FROM ValidationSource V
        CROSS APPLY
        (
            SELECT 'PR Company', 'PRCo', 'Invalid PR Company#'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPRCO C WITH (NOLOCK) WHERE C.PRCo = V.PRCo)

            UNION ALL
            SELECT 'PR Employee', 'Employee', 'Invalid PR Employee# must be between 1 and 999999'
            WHERE V.Employee NOT BETWEEN 1 AND 999999

            UNION ALL
            SELECT 'Sort Name', 'SortName', 'Sort Name must be uppercase'
            WHERE V.SortName <> UPPER(V.SortName)

            UNION ALL
            SELECT 'Sort Name', 'SortName', 'Sort Name must be unique'
            WHERE EXISTS (SELECT 1 FROM dbo.bPREH P WITH (NOLOCK)
                          WHERE P.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),P.SortName) = V.SortName)

            UNION ALL
            SELECT 'Country', 'Country', 'Invalid Country'
            WHERE NULLIF(V.Country,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCountry C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.Country) = V.Country)

            UNION ALL
            SELECT 'State', 'State', 'Invalid Country and State combination'
            WHERE NULLIF(V.State,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1
                              FROM dbo.bHQCO HQCO WITH (NOLOCK)
                              JOIN dbo.bHQST HQST WITH (NOLOCK)
                                ON HQST.Country = ISNULL(NULLIF(V.Country,''), HQCO.DefaultCountry)
                               AND CONVERT(NVARCHAR(4000),HQST.State) = V.State
                              WHERE HQCO.HQCo = V.PRCo)

            UNION ALL
            SELECT 'PAYG Email', 'EmailPAYGSumYN', 'PAYG Summary emailing is only allowed in AU Countries.'
            WHERE V.EmailPAYGSumYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT '1095C Email', 'Email1095CYN', '1095C emailing is only allowed in US Countries.'
            WHERE V.Email1095CYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'W2 Email', 'EmailW2YN', 'W2 emailing is only allowed in US Countries.'
            WHERE V.EmailW2YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'T4 Email', 'EmailT4YN', 'T4 Slip emailing is only allowed in CA Countries.'
            WHERE V.EmailT4YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'SSN', 'SSN', 'Duplicate SSN within company - Existing PRCo: ' + CONVERT(VARCHAR(10),DUP.PRCo) + ', Employee: ' + CONVERT(VARCHAR(20),DUP.Employee)
            FROM(SELECT TOP 1 P.PRCo , P.Employee FROM dbo.bPREH P WITH (NOLOCK) JOIN dbo.bHQCO H WITH (NOLOCK) ON H.HQCo = V.PRCo WHERE	P.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),P.SSN) = V.SSN
                AND (H.DefaultCountry <> 'AU' OR V.SSN NOT IN ( '333-333-333' , '444-444-444' , '111-111-111' , '000-000-000' , '987-654-321') )
                ORDER BY P.Employee) DUP

            UNION ALL
            SELECT 'Race', 'Race', 'Invalid Race Code'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPRRC R WITH (NOLOCK)
                              WHERE R.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),R.Race) = V.Race)

            UNION ALL
            SELECT 'PR Group', 'PRGroup', CASE WHEN V.PRGroup IS NULL THEN 'PR Group cannot be blank' ELSE 'Invalid PR Group' END
            WHERE V.PRGroup IS NULL 
                OR NOT EXISTS(SELECT 1 FROM dbo.bPRGR G WITH (NOLOCK) WHERE G.PRCo = V.PRCo AND G.PRGroup = TRY_CONVERT(INT,V.PRGroup))

            UNION ALL
            SELECT 'PR Department', 'PRDept', 'Invalid PR Department'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPRDP D WITH (NOLOCK)
                              WHERE D.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),D.PRDept) = V.PRDept)

            UNION ALL
            SELECT 'Craft', 'Craft', 'Invalid Craft'
            WHERE NULLIF(V.Craft,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCM C WITH (NOLOCK)
                              WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Craft) = V.Craft)

            UNION ALL
            SELECT 'Craft/Class', 'Class', 'Missing Craft'
            WHERE NULLIF(V.Craft,'') IS NULL AND NULLIF(V.Class,'') IS NOT NULL

            UNION ALL 
            SELECT 'Craft/Class', 'Class', 'Invalid Craft/Class combination - Craft: '+ ISNULL(V.Craft,'<blank>')+ ', Class: '+ ISNULL(V.Class,'<blank>')
            WHERE	V.Class IS NOT NULL
	            AND NOT EXISTS(SELECT 1 FROM dbo.bPRCC CC WITH (NOLOCK) WHERE	CC.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),CC.Craft) = V.Craft AND CONVERT(NVARCHAR(4000),CC.Class) = V.Class)

            UNION ALL
            SELECT 'Insurance Code', 'InsCode', 'Invalid Insurance Code'
            WHERE NULLIF(V.InsCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQIC I WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),I.InsCode) = V.InsCode)

            UNION ALL
            SELECT 'Tax State', 'TaxState', 'Invalid Tax State'
            WHERE NULLIF(V.TaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.TaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Unemployment State', 'UnempState', 'Invalid Unemployment State'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.UnempState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Insurance State', 'InsState', 'Invalid Insurance State'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.InsState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Local Code', 'LocalCode', 'Invalid Local Code'
            WHERE NULLIF(V.LocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK)
                              WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.LocalCode)

            UNION ALL
            SELECT 'Work Office Tax State', 'WOTaxState', 'Invalid Work Office Tax State'
            WHERE NULLIF(V.WOTaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.WOTaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Work Office Local Code', 'WOLocalCode', 'Invalid Work Office Local Code'
            WHERE NULLIF(V.WOLocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK)
                              WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.WOLocalCode)

            UNION ALL
            SELECT 'GL Company', 'GLCo', 'Invalid GL Company'
            WHERE NULLIF(V.GLCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bGLCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.GLCo) = V.GLCo)

            UNION ALL
            SELECT 'JC Company', 'JCCo', 'Invalid JC Company'
            WHERE NULLIF(V.JCCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.JCCo) = V.JCCo)

            UNION ALL
            SELECT 'Job', 'Job', 'Invalid Job'
            WHERE NULLIF(V.Job,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCJM J WITH (NOLOCK)
                              WHERE CONVERT(NVARCHAR(4000),J.JCCo) = V.JCCo AND CONVERT(NVARCHAR(4000),J.Job) = V.Job)

            UNION ALL
            SELECT 'Crew', 'Crew', 'Invalid Crew'
            WHERE NULLIF(V.Crew,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCR C WITH (NOLOCK)
                              WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Crew) = V.Crew)

            UNION ALL
            SELECT 'Earnings Code', 'EarnCode', 'Invalid Earnings Code'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPREC E WITH (NOLOCK)
                              WHERE E.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),E.EarnCode) = V.EarnCode)

            UNION ALL
            SELECT 'OT Schedule', 'OTSched', 'Invalid OT Schedule'
            WHERE NULLIF(V.OTSched,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROT O WITH (NOLOCK)
                              WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OTSched) = V.OTSched)

            UNION ALL
            SELECT 'Occupational Category', 'OccupCat', 'Invalid Occupational Category'
            WHERE NULLIF(V.OccupCat,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROP O WITH (NOLOCK)
                              WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OccupCat) = V.OccupCat)

            UNION ALL
            SELECT 'Direct Deposit', 'DirDeposit', 'Routing Transit#, Bank Acct, and Account Type are required with PreNote or Active Direct Deposits'
            WHERE V.DirDeposit IN ('P','A')
              AND (NULLIF(V.RoutingId,'') IS NULL OR NULLIF(V.BankAcct,'') IS NULL OR NULLIF(V.AcctType,'') IS NULL)

            UNION ALL
            SELECT 'Direct Deposit', 'AcctType', 'Direct Deposit Account Type must be ''C'' or ''S'''
            WHERE V.DirDeposit IN ('P','A') AND V.AcctType NOT IN ('C','S')

            UNION ALL
            SELECT 'Email', 'Email', 'Email address is required to enable emailing of pay stubs or tax documents.'
            WHERE (V.PayMethodDelivery <> 'N' OR V.Email1095CYN <> 'N' OR V.EmailW2YN <> 'N' OR V.EmailPAYGSumYN <> 'N' OR V.EmailT4YN <> 'N')
              AND NULLIF(V.Email,'') IS NULL

            UNION ALL
            SELECT 'Separation Reason', 'SeparationReason', 'Separation Reason is not one of the available choices.'
            WHERE NULLIF(V.SeparationReason,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK)
                              WHERE D.ComboType = 'PRSeparationReason' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.SeparationReason)

            UNION ALL
            SELECT 'CA Program Account', 'CAProgramAccount', 'Invalid CAProgramAccount'
            WHERE NULLIF(V.CAProgramAccount,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vPRCAProgramAccounts A WITH (NOLOCK)
                              WHERE A.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),A.CAProgramAccount) = V.CAProgramAccount)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Invalid Timesheet Reviewer Group'
            WHERE NULLIF(V.TimesheetRevGroup,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK)
                              WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Inactive Timesheet Reviewer Group'
            WHERE EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.Active = 'N')

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Reviewer Group must be a ReviewerGroupType of Timesheet'
            WHERE EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.ReviewerGroupType <> 2)

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type is available only in AU Companies'
            WHERE NULLIF(V.PAYGIncomeType,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type must be one of the following: ' + SUBSTRING((SELECT ',' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRAUPAYGIncomeType' FOR XML PATH('')),2,255)
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK)
                              WHERE D.ComboType = 'PRAUPAYGIncomeType' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.PAYGIncomeType)

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code is available only in AU Companies'
            WHERE NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Valid Income Stream Country Code is required for any Working Holiday Maker employee'
            WHERE V.PAYGIncomeType = 'H'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND (NOT EXISTS (SELECT 1 FROM dbo.vCountryCodesISO3166 I WITH (NOLOCK) WHERE I.Alpha2Code = V.IncomeStreamCountry)
                   OR V.IncomeStreamCountry IN ('AU','CC','CX','HM','NF'))

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code must be null for any Salary and Wage employee'
            WHERE V.PAYGIncomeType = 'S' AND NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN: ' + ISNULL(V.SSN,'') + ' not in format xxx-xx-xxxx where x is a digit'
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN/SIN/TFN format: ' + ISNULL(V.SSN,'')
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry IN ('CA','AU'))
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9][0-9]-[0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid Routing #: ' + ISNULL(V.RoutingId,'') + ' not 9 digits'
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid BSB #: ' + ISNULL(V.RoutingId,'') + ' not 6 digits'
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 17 characters'
            WHERE LEN(V.BankAcct) > 17
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 12 characters'
            WHERE LEN(V.BankAcct) > 12
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' contains characters other than hyphens or alphanumerics'
            WHERE PATINDEX('%[^0-9a-zA-Z-]%',V.BankAcct) <> 0
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther value required when GenderIdentity = O.'
            WHERE V.GenderIdentity = 'O' AND NULLIF(V.GenderIdentityOther,'') IS NULL

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther should be null when GenderIdentity is not O.'
            WHERE V.GenderIdentity <> 'O' AND NULLIF(V.GenderIdentityOther,'') IS NOT NULL

            UNION ALL
            SELECT 'AP Vendor', 'APVendor', 'AP Vendor is already assigned to a different employee.'
            WHERE NULLIF(V.APVendor,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bPREH P WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),P.APVendorGroup) = V.APVendorGroup
                            AND CONVERT(NVARCHAR(4000),P.APVendor) = V.APVendor
                            AND P.Employee <> V.Employee)

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) is available only in CA Companies'
            WHERE NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) must be either null or one of the following: ' + SUBSTRING((SELECT ', ' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRT4DentalBenefits' FOR XML PATH('')),3,255)
            WHERE NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK)
                              WHERE D.ComboType = 'PRT4DentalBenefits' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.DentalBenefitsCode)
        ) E (Validation, ColumnName, ErrorMessage)
    WHERE V.ActionType = 'INSERT'
),
UpdateValidationErrors AS
(
    SELECT V.ImportId, V.ImportTemplate, V.Form, V.RecordSeq, V.PRCo, V.Employee, V.ActionType
         , E.Validation, E.ColumnName, E.ErrorMessage
    FROM ValidationSource V
        JOIN dbo.bPREH P WITH (NOLOCK)
            ON  P.KeyID = V.ExistingKeyID
        CROSS APPLY
        (
            SELECT 'Sort Name', 'SortName', 'Sort Name must be uppercase'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SortName')
              AND ISNULL(V.SortName,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SortName),'')
              AND V.SortName <> UPPER(V.SortName)

            UNION ALL
            SELECT 'Sort Name', 'SortName', 'Sort Name is not unique'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SortName')
              AND ISNULL(V.SortName,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SortName),'')
              AND EXISTS (SELECT 1 FROM dbo.bPREH X WITH (NOLOCK)
                          WHERE X.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),X.SortName) = V.SortName AND X.KeyID <> V.ExistingKeyID)

            UNION ALL
            SELECT 'Country', 'Country', 'Invalid Country'
            WHERE ISNULL(V.Country,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Country),'')
              AND NULLIF(V.Country,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCountry C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.Country) = V.Country)

            UNION ALL
            SELECT 'Country/State', 'State', 'Invalid Country and State combination'
            WHERE (EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('State','Country')))
              AND (ISNULL(V.State,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.State),'') OR ISNULL(V.Country,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Country),''))
              AND NULLIF(V.State,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = ISNULL(NULLIF(V.Country,''),H.DefaultCountry) AND CONVERT(NVARCHAR(4000),S.State) = V.State
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'SSN', 'SSN', 'Duplicate SSN within company - Existing PRCo: ' + CONVERT(VARCHAR(10),DUP.PRCo) + ', Employee: ' + CONVERT(VARCHAR(20),DUP.Employee)
            FROM(SELECT TOP 1 X.PRCo , X.Employee FROM dbo.bPREH X WITH (NOLOCK) JOIN dbo.bHQCO H WITH (NOLOCK) ON H.HQCo = V.PRCo WHERE	X.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),X.SSN) = V.SSN
                AND X.KeyID <> V.ExistingKeyID AND (H.DefaultCountry <> 'AU' OR V.SSN NOT IN ( '333-333-333' , '444-444-444' , '111-111-111', '000-000-000' , '987-654-321'))
		        ORDER BY X.Employee) DUP
            WHERE EXISTS
            	(
            		SELECT 1
            		FROM ValidationUpdated U
            		WHERE	U.ImportId		= V.ImportId
            			AND U.Form			= V.Form
            			AND U.RecordSeq		= V.RecordSeq
            			AND U.ColumnName	= 'SSN'
            	)
            	AND ISNULL(V.SSN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SSN),'')

            UNION ALL
            SELECT 'Race', 'Race', 'Invalid Race Code'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Race')
              AND ISNULL(V.Race,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Race),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRRC R WITH (NOLOCK) WHERE R.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),R.Race) = V.Race)
              
            UNION ALL
            SELECT 'PR Group', 'PRGroup', CASE WHEN V.PRGroup IS NULL THEN 'PR Group cannot be blank' ELSE 'Invalid PR Group' END
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE	U.ImportId		= V.ImportId AND U.Form			= V.Form AND U.RecordSeq		= V.RecordSeq AND U.ColumnName	= 'PRGroup')
	            AND (V.PRGroup IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.bPRGR G WITH (NOLOCK) WHERE	G.PRCo = V.PRCo AND G.PRGroup = TRY_CONVERT(INT,V.PRGroup)))

            UNION ALL
            SELECT 'PR Department', 'PRDept', 'Invalid PR Department'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'PRDept')
              AND ISNULL(V.PRDept,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PRDept),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRDP D WITH (NOLOCK) WHERE D.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),D.PRDept) = V.PRDept)

            UNION ALL
            SELECT 'Craft', 'Craft', 'Invalid Craft'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Craft')
              AND ISNULL(V.Craft,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Craft),'')
              AND NULLIF(V.Craft,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCM C WITH (NOLOCK) WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Craft) = V.Craft)

            UNION ALL
            SELECT 'Craft/Class', 'Class', 'Missing Craft'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('Craft','Class'))
              AND (ISNULL(V.Craft,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Craft),'') OR ISNULL(V.Class,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Class),''))
              AND NULLIF(V.Craft,'') IS NULL AND NULLIF(V.Class,'') IS NOT NULL

            UNION ALL 
            SELECT 'Craft/Class', 'Class', 'Invalid Craft/Class combination - Craft: ' + ISNULL(V.Craft,'<blank>') + ', Class: ' + ISNULL(V.Class,'<blank>')
            WHERE EXISTS(SELECT 1 FROM ValidationUpdated U WHERE	U.ImportId		= V.ImportId AND U.Form			= V.Form AND U.RecordSeq		= V.RecordSeq AND U.ColumnName IN ('Craft','Class'))
	            AND (ISNULL(V.Craft,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Craft),'') OR ISNULL(V.Class,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Class),''))
	            AND V.Class IS NOT NULL
	            AND NOT EXISTS(SELECT 1 FROM dbo.bPRCC CC WITH (NOLOCK) WHERE	CC.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),CC.Craft) = V.Craft AND CONVERT(NVARCHAR(4000),CC.Class) = V.Class)

            UNION ALL
            SELECT 'Insurance Code', 'InsCode', 'Invalid Insurance Code'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'InsCode')
              AND ISNULL(V.InsCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.InsCode),'')
              AND NULLIF(V.InsCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQIC I WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),I.InsCode) = V.InsCode)

            UNION ALL
            SELECT 'Tax State', 'TaxState', 'Invalid Tax State'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TaxState')
              AND ISNULL(V.TaxState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TaxState),'')
              AND NULLIF(V.TaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.TaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Unemployment State', 'UnempState', 'Invalid Unemployment State'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'UnempState')
              AND ISNULL(V.UnempState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.UnempState),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.UnempState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Insurance State', 'InsState', 'Invalid Insurance State'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'InsState')
              AND ISNULL(V.InsState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.InsState),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.InsState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Local Code', 'LocalCode', 'Invalid Local Code'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'LocalCode')
              AND ISNULL(V.LocalCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.LocalCode),'')
              AND NULLIF(V.LocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK) WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.LocalCode)

            UNION ALL
            SELECT 'Work Office Tax State', 'WOTaxState', 'Invalid Work Office Tax State'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'WOTaxState')
              AND ISNULL(V.WOTaxState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.WOTaxState),'')
              AND NULLIF(V.WOTaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.WOTaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Work Office Local Code', 'WOLocalCode', 'Invalid Work Office Local Code'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'WOLocalCode')
              AND ISNULL(V.WOLocalCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.WOLocalCode),'')
              AND NULLIF(V.WOLocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK) WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.WOLocalCode)

            UNION ALL
            SELECT 'GL Company', 'GLCo', 'Invalid GL Company'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'GLCo')
              AND ISNULL(V.GLCo,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.GLCo),'')
              AND NULLIF(V.GLCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bGLCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.GLCo) = V.GLCo)

            UNION ALL
            SELECT 'JC Company', 'JCCo', 'Invalid JC Company'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'JCCo')
              AND ISNULL(V.JCCo,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.JCCo),'')
              AND NULLIF(V.JCCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.JCCo) = V.JCCo)

            UNION ALL
            SELECT 'Job', 'Job', 'Invalid Job'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('JCCo','Job'))
              AND (ISNULL(V.JCCo,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.JCCo),'') OR ISNULL(V.Job,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Job),''))
              AND NULLIF(V.Job,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCJM J WITH (NOLOCK)
                              WHERE CONVERT(NVARCHAR(4000),J.JCCo) = V.JCCo AND CONVERT(NVARCHAR(4000),J.Job) = V.Job)

            UNION ALL
            SELECT 'Crew', 'Crew', 'Invalid Crew'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Crew')
              AND ISNULL(V.Crew,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Crew),'')
              AND NULLIF(V.Crew,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCR C WITH (NOLOCK) WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Crew) = V.Crew)

            UNION ALL
            SELECT 'Earnings Code', 'EarnCode', 'Invalid Earnings Code'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EarnCode')
              AND ISNULL(V.EarnCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EarnCode),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bPREC E WITH (NOLOCK) WHERE E.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),E.EarnCode) = V.EarnCode)

            UNION ALL
            SELECT 'OT Schedule', 'OTSched', 'Invalid OT Schedule'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'OTSched')
              AND ISNULL(V.OTSched,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.OTSched),'')
              AND NULLIF(V.OTSched,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROT O WITH (NOLOCK) WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OTSched) = V.OTSched)

            UNION ALL
            SELECT 'Occupational Category', 'OccupCat', 'Invalid OT Schedule'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'OccupCat')
              AND ISNULL(V.OccupCat,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.OccupCat),'')
              AND NULLIF(V.OccupCat,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROP O WITH (NOLOCK) WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OccupCat) = V.OccupCat)

            UNION ALL
            SELECT 'Direct Deposit', 'DirDeposit', 'Routing Transit#, Bank Acct, and Account Type are required with PreNote or Active Direct Deposits'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('DirDeposit','RoutingId','BankAcct','AcctType'))
              AND (ISNULL(V.DirDeposit,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.DirDeposit),'') OR ISNULL(V.RoutingId,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.RoutingId),'') OR ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'') OR ISNULL(V.AcctType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.AcctType),''))
              AND V.DirDeposit IN ('P','A')
              AND (NULLIF(V.RoutingId,'') IS NULL OR NULLIF(V.BankAcct,'') IS NULL OR NULLIF(V.AcctType,'') IS NULL)

            UNION ALL
            SELECT 'Direct Deposit', 'AcctType', 'Direct Deposit Account Type must be ''C'' or ''S'''
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('DirDeposit','RoutingId','BankAcct','AcctType'))
              AND V.DirDeposit IN ('P','A') AND V.AcctType NOT IN ('C','S')

            UNION ALL
            SELECT 'Email', 'Email', 'Email address is required to enable emailing of pay stubs or tax documents.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('Email','PayMethodDelivery','EmailPAYGSumYN','Email1095CYN','EmailT4YN','EmailW2YN'))
              AND ISNULL(V.Email,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Email),'')
              AND (V.PayMethodDelivery <> 'N' OR V.EmailPAYGSumYN <> 'N' OR V.Email1095CYN <> 'N' OR V.EmailT4YN <> 'N' OR V.EmailW2YN <> 'N')
              AND NULLIF(V.Email,'') IS NULL

            UNION ALL
            SELECT 'Separation Reason', 'SeparationReason', 'Separation Reason is not one of the available choices.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SeparationReason')
              AND ISNULL(V.SeparationReason,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SeparationReason),'')
              AND NULLIF(V.SeparationReason,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK) WHERE D.ComboType = 'PRSeparationReason' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.SeparationReason)

            UNION ALL
            SELECT 'CA Program Account', 'CAProgramAccount', 'Invalid CAProgramAccount'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'CAProgramAccount')
              AND ISNULL(V.CAProgramAccount,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.CAProgramAccount),'')
              AND NULLIF(V.CAProgramAccount,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vPRCAProgramAccounts A WITH (NOLOCK) WHERE A.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),A.CAProgramAccount) = V.CAProgramAccount)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Invalid Timesheet Reviewer Group'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TimesheetRevGroup')
              AND ISNULL(V.TimesheetRevGroup,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TimesheetRevGroup),'')
              AND NULLIF(V.TimesheetRevGroup,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Inactive Timesheet Reviewer Group'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TimesheetRevGroup')
              AND ISNULL(V.TimesheetRevGroup,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TimesheetRevGroup),'')
              AND EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.Active = 'N')

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Reviewer Group must be a ReviewerGroupType of Timesheet'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TimesheetRevGroup')
              AND ISNULL(V.TimesheetRevGroup,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TimesheetRevGroup),'')
              AND EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.ReviewerGroupType <> 2)

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN: ' + ISNULL(V.SSN,'') + ' not in format xxx-xx-xxxx where x is a digit'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SSN')
              AND ISNULL(V.SSN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SSN),'')
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid Routing #: ' + ISNULL(V.RoutingId,'') + ' not 9 digits'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'RoutingId')
              AND ISNULL(V.RoutingId,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.RoutingId),'')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 17 characters'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'BankAcct')
              AND ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'')
              AND LEN(V.BankAcct) > 17
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther value required when GenderIdentity = O.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('GenderIdentity','GenderIdentityOther'))
              AND V.GenderIdentity = 'O' AND NULLIF(V.GenderIdentityOther,'') IS NULL

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther should be null when GenderIdentity is not O.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('GenderIdentity','GenderIdentityOther'))
              AND V.GenderIdentity <> 'O' AND NULLIF(V.GenderIdentityOther,'') IS NOT NULL

            UNION ALL
            SELECT 'AP Vendor', 'APVendor', 'AP Vendor is already assigned to a different employee.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'APVendor')
              AND EXISTS (SELECT 1 FROM dbo.bPREH X WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),X.APVendorGroup) = V.APVendorGroup
                            AND CONVERT(NVARCHAR(4000),X.APVendor) = V.APVendor
                            AND X.Employee <> V.Employee)

            UNION ALL
            SELECT 'PAYG Email', 'EmailPAYGSumYN', 'PAYG Summary emailing is only allowed in AU Countries.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EmailPAYGSumYN')
              AND ISNULL(V.EmailPAYGSumYN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EmailPAYGSumYN),'')
              AND V.EmailPAYGSumYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT '1095C Email', 'Email1095CYN', '1095C emailing is only allowed in US Countries.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Email1095CYN')
              AND ISNULL(V.Email1095CYN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Email1095CYN),'')
              AND V.Email1095CYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'W2 Email', 'EmailW2YN', 'W2 emailing is only allowed in US Countries.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EmailW2YN')
              AND ISNULL(V.EmailW2YN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EmailW2YN),'')
              AND V.EmailW2YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'T4 Email', 'EmailT4YN', 'T4 Slip emailing is only allowed in CA Countries.'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EmailT4YN')
              AND ISNULL(V.EmailT4YN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EmailT4YN),'')
              AND V.EmailT4YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type is available only in AU Companies'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'PAYGIncomeType')
              AND ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'')
              AND NULLIF(V.PAYGIncomeType,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type must be one of the following: ' + SUBSTRING((SELECT ',' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRAUPAYGIncomeType' FOR XML PATH('')),2,255)
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'PAYGIncomeType')
              AND ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'')
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK) WHERE D.ComboType = 'PRAUPAYGIncomeType' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.PAYGIncomeType)

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code is available only in AU Companies'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'IncomeStreamCountry')
              AND ISNULL(V.IncomeStreamCountry,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.IncomeStreamCountry),'')
              AND NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Valid Income Stream Country Code is required for any Working Holiday Maker employee'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('PAYGIncomeType','IncomeStreamCountry'))
              AND (ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'') OR ISNULL(V.IncomeStreamCountry,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.IncomeStreamCountry),''))
              AND V.PAYGIncomeType = 'H'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND (NOT EXISTS (SELECT 1 FROM dbo.vCountryCodesISO3166 I WITH (NOLOCK) WHERE I.Alpha2Code = V.IncomeStreamCountry)
                   OR V.IncomeStreamCountry IN ('AU','CC','CX','HM','NF'))

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code must be null for any Salary and Wage employee'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('PAYGIncomeType','IncomeStreamCountry'))
              AND (ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'') OR ISNULL(V.IncomeStreamCountry,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.IncomeStreamCountry),''))
              AND V.PAYGIncomeType = 'S' AND NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN/SIN/TFN format: ' + ISNULL(V.SSN,'')
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SSN')
              AND ISNULL(V.SSN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SSN),'')
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry IN ('CA','AU'))
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9][0-9]-[0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid BSB #: ' + ISNULL(V.RoutingId,'') + ' not 6 digits'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'RoutingId')
              AND ISNULL(V.RoutingId,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.RoutingId),'')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 12 characters'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'BankAcct')
              AND ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'')
              AND LEN(V.BankAcct) > 12
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' contains characters other than hyphens or alphanumerics'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'BankAcct')
              AND ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'')
              AND PATINDEX('%[^0-9a-zA-Z-]%',V.BankAcct) <> 0
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) is available only in CA Companies'
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'DentalBenefitsCode')
              AND ISNULL(V.DentalBenefitsCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.DentalBenefitsCode),'')
              AND NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) must be either null or one of the following: ' + SUBSTRING((SELECT ', ' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRT4DentalBenefits' FOR XML PATH('')),3,255)
            WHERE EXISTS (SELECT 1 FROM ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'DentalBenefitsCode')
              AND ISNULL(V.DentalBenefitsCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.DentalBenefitsCode),'')
              AND NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK) WHERE D.ComboType = 'PRT4DentalBenefits' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.DentalBenefitsCode)
        ) E (Validation, ColumnName, ErrorMessage)
    WHERE V.ActionType = 'UPDATE'
),
ValidationErrorsAll AS
(
    SELECT * FROM InsertValidationErrors
    UNION ALL
    SELECT * FROM UpdateValidationErrors
),
ValidationErrorsRanked AS
(
    SELECT
          ImportId
        , ImportTemplate
        , Form
        , RecordSeq
        , PRCo
        , Employee
        , ActionType
        , Validation
        , ColumnName
        , ErrorMessage
        , RowNum = ROW_NUMBER() OVER
            (
                PARTITION BY ImportId, Form, RecordSeq, PRCo, Employee, ActionType, ErrorMessage
                ORDER BY Validation, ColumnName
            )
    FROM ValidationErrorsAll
),
ValidationErrors AS
(
    SELECT
          ImportId
        , ImportTemplate
        , Form
        , RecordSeq
        , PRCo
        , Employee
        , ActionType
        , Validation
        , ColumnName
        , ErrorMessage
    FROM ValidationErrorsRanked
    WHERE RowNum = 1
),
EmployeeNames AS
(
    SELECT
          R.ImportId
        , R.ImportTemplate
        , R.Form
        , R.RecordSeq
        , EmployeeName =
            MAX(CASE WHEN R.ColumnName = 'LastName' THEN R.NewValue END)
            + ', '
            + MAX(CASE WHEN R.ColumnName = 'FirstName' THEN R.NewValue END)
    FROM Results R
    GROUP BY R.ImportId, R.ImportTemplate, R.Form, R.RecordSeq
),
Final AS
(
    SELECT DISTINCT
          ImportId              = A.ImportId
        , ImportTemplate        = A.ImportTemplate
        , ImportTemplateDesc    = IMTH.Description
        , Form                  = A.Form
        , FormTitle             = DDFH.Title
        , RecordSeq             = A.RecordSeq
        , PRCo                  = A.PRCo
        , Employee              = A.Employee
        , EmployeeName          = CASE WHEN A.NewEmployeeYN = 'Y'
                                       THEN ISNULL(EN.EmployeeName,'New Employee')
                                       ELSE PREHFullName.FullName
                                  END
        , Identifier            = A.Identifier
        , ColumnName            = A.ColumnName
        , ColumnDesc            = A.ColumnDesc
        , OldValue              = A.OldValue
        , NewValue              = A.NewValue
        , ErrorMsg              = CASE WHEN A.Identifier = 0 THEN NULL ELSE ERR.ErrorMsg END
        , ChangedFieldYN        = A.ChangedFieldYN
        , RecordType            = CASE WHEN A.Identifier = 0 THEN 'H' ELSE 'D' END
        , NewEmployeeYN         = A.NewEmployeeYN
    FROM Results A
        LEFT JOIN DDFHShared DDFH
            ON  A.Form = DDFH.Form
        LEFT JOIN IMTH IMTH
            ON  A.ImportTemplate = IMTH.ImportTemplate
        LEFT JOIN PREHFullName
            ON  A.PRCo      = PREHFullName.PRCo
            AND A.Employee  = PREHFullName.Employee
        LEFT JOIN EmployeeNames EN
            ON  A.ImportId       = EN.ImportId
            AND A.ImportTemplate = EN.ImportTemplate
            AND A.Form           = EN.Form
            AND A.RecordSeq      = EN.RecordSeq
        OUTER APPLY
        (
            SELECT ErrorMsg = STUFF
                (
                    (
                        SELECT '; ' + E.ErrorMessage
                        FROM ValidationErrors E
                        WHERE E.ImportId       = A.ImportId
                            AND E.ImportTemplate = A.ImportTemplate
                            AND E.Form           = A.Form
                            AND E.RecordSeq      = A.RecordSeq
                            AND E.PRCo           = A.PRCo
                            AND E.Employee       = A.Employee
                            AND E.ColumnName     = A.ColumnName
                        ORDER BY E.Validation, E.ErrorMessage
                        FOR XML PATH(''), TYPE
                    ).value('.','NVARCHAR(MAX)')
                ,1,2,'')
        ) ERR
)
SELECT
      ImportId
    , ImportTemplate
    , ImportTemplateDesc
    , Form
    , FormTitle
    , RecordSeq
    , PRCo
    , Employee
    , EmployeeName
    , Identifier
    , ColumnName
    , ColumnDesc
    , OldValue
    , NewValue
    , ErrorMsg
    , ChangedFieldYN
    , RecordType
    , NewEmployeeYN
    , RowNum = CONVERT(INT,ROW_NUMBER() OVER
        (
            ORDER BY
                  ImportId
                , PRCo
                , Employee
                , CASE RecordType WHEN 'H' THEN 1 ELSE 2 END
                , Identifier
                , ColumnName
        ))
FROM Final
GO

/*
Crystal Report parameter filtering

ImportId:
    {dbo.cvBIG_ADPEmployeeImportCompare.ImportId} = {?ImportId}

PRCo:
    ISNULL({?PRCo},0) = 0
    OR {dbo.cvBIG_ADPEmployeeImportCompare.PRCo} = {?PRCo}

Employee:
    ISNULL({?Employee},0) = 0
    OR {dbo.cvBIG_ADPEmployeeImportCompare.Employee} = {?Employee}

Changes Only:
    {?ChangesOnlyYN} = 'N'
    OR {dbo.cvBIG_ADPEmployeeImportCompare.ChangedFieldYN} = 'Y'

Errors Only:
    {?ErrorsOnlyYN} = 'N'
    OR NOT ISNULL({dbo.cvBIG_ADPEmployeeImportCompare.ErrorMsg})
*/
