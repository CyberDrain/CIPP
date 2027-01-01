import { Layout as DashboardLayout } from '../../../layouts/index'
import { CippIcons } from '../../../utils/icon-registry'
import { useRouter } from 'next/router'
import {
  Box,
  Stack,
  Typography,
  Accordion,
  AccordionSummary,
  AccordionDetails,
  Chip,
} from '@mui/material'
import { HeaderedTabbedLayout } from '../../../layouts/HeaderedTabbedLayout'
import tabOptions from './tabOptions.json'
import { CippDataTable } from '../../../components/CippTable/CippDataTable'
import { CippHead } from '../../../components/CippComponents/CippHead'
import { ApiGetCall } from '../../../api/ApiCall'
import { getStandards } from '../../../utils/standards-data'
import { createDriftManagementActions } from '../../../components/CippComponents/CippDriftManagementActions'
import { useSettings } from '../../../hooks/use-settings'
import { CippAutoComplete } from '../../../components/CippComponents/CippAutocomplete'
import { useEffect } from 'react'

const PoliciesDeployedPage = () => {
  const userSettingsDefaults = useSettings()
  const router = useRouter()
  const { templateId } = router.query
  const tenantFilter = router.query.tenantFilter || userSettingsDefaults.tenantFilter

  // API call to get standards template data
  const standardsApi = ApiGetCall({
    url: '/api/listStandardTemplates',
    queryKey: 'ListStandardsTemplates-Drift',
  })

  // API call to get standards comparison data
  const comparisonApi = ApiGetCall({
    url: '/api/ListStandardsCompare',
    data: {
      TemplateId: templateId,
      TenantFilter: tenantFilter,
      CompareToStandard: true,
    },
    queryKey: `StandardsCompare-${templateId}-${tenantFilter}`,
    enabled: !!templateId && !!tenantFilter,
  })

  // API call to get drift data for deviation statuses
  const driftApi = ApiGetCall({
    url: '/api/listTenantDrift',
    data: {
      tenantFilter: tenantFilter,
      standardsId: templateId,
    },
    queryKey: `TenantDrift-${templateId}-${tenantFilter}`,
    enabled: !!templateId && !!tenantFilter,
  })

  // API call to get all Intune templates for displayName lookup
  const intuneTemplatesApi = ApiGetCall({
    url: '/api/ListIntuneTemplates',
    queryKey: 'ListIntuneTemplates',
  })

  // API call to get all CA templates for displayName lookup
  const caTemplatesApi = ApiGetCall({
    url: '/api/ListCATemplates',
    queryKey: 'ListCATemplates',
  })

  // Find the current template from standards data
  const currentTemplate = (standardsApi.data || []).find((template) => template.GUID === templateId)
  const templateStandards = currentTemplate?.standards || {}
  const comparisonData = comparisonApi.data?.[0] || {}

  // listTenantDrift returns one row per drift template, with its deviations in allDeviations
  const deviations = (Array.isArray(driftApi.data) ? driftApi.data : [])
    .filter((row) => row.standardId === templateId && row.tenantFilter === tenantFilter)
    .flatMap((row) => row.allDeviations ?? [])
    .map((deviation) => ({
      ...deviation,
      // Drift keeps a quarantine policy name hex encoded, the comparison data has it decoded
      standardName: deviation.standardName?.replace(
        /(?<=^standards\.QuarantineTemplate\.).+/,
        (hex) => hex.replace(/../g, (pair) => String.fromCharCode(parseInt(pair, 16)))
      ),
    }))
  const getDeviation = (standardKey) =>
    deviations.find((deviation) => deviation.standardName === `standards.${standardKey}`)

  // Helper function to get status from comparison data with deviation status
  const getStatus = (standardKey) => {
    const comparisonKey = `standards.${standardKey}`
    const comparisonItem = comparisonData[comparisonKey]
    const value = comparisonItem?.Value

    // If value is true, it's deployed and compliant
    if (value === true) {
      return 'Deployed'
    }

    // Check if ExpectedValue and CurrentValue match (like drift.js does)
    if (comparisonItem?.ExpectedValue && comparisonItem?.CurrentValue) {
      try {
        const expectedStr = JSON.stringify(comparisonItem.ExpectedValue)
        const currentStr = JSON.stringify(comparisonItem.CurrentValue)
        if (expectedStr === currentStr) {
          return 'Deployed'
        }
      } catch (e) {
        console.error('Error comparing values:', e)
      }
    }

    // A deviation that was accepted, denied or marked customer specific keeps that status
    const reviewStatus = getDeviation(standardKey)?.Status
    if (reviewStatus && reviewStatus !== 'New') {
      return `Deviation - ${reviewStatus}`
    }

    // If value is explicitly false, it means not deployed (not a deviation)
    if (value === false) {
      return 'Not Deployed'
    }

    // Only return "Deviation - New" if we have comparison data but value is null
    if (comparisonItem) {
      return 'Deviation - New'
    }

    return 'Not Configured'
  }

  // Helper function to get display name from drift data
  const getDisplayNameFromDrift = (standardKey, templateValue = null, templateType = null) => {
    const deviation = getDeviation(standardKey)

    // If found in drift data, return the display name
    if (deviation?.standardDisplayName) {
      return deviation.standardDisplayName
    }

    // If not found in drift data and this is an Intune template, look it up in the Intune templates API
    if (templateType === 'IntuneTemplate' && templateValue && intuneTemplatesApi.data) {
      const template = intuneTemplatesApi.data.find((t) => t.GUID === templateValue)
      if (template?.Displayname) {
        return template.Displayname
      }
    }

    // If not found in drift data and this is a CA template, look it up in the CA templates API
    if (templateType === 'ConditionalAccessTemplate' && templateValue && caTemplatesApi.data) {
      const template = caTemplatesApi.data.find((t) => t.GUID === templateValue)
      if (template?.displayName) {
        return template.displayName
      }
    }

    return null
  }

  // Helper function to get last refresh date
  const getLastRefresh = (standardKey) => {
    const comparisonKey = `standards.${standardKey}`
    const lastRefresh = comparisonData[comparisonKey]?.LastRefresh
    return lastRefresh ? new Date(lastRefresh).toLocaleDateString() : 'N/A'
  }

  // Helper function to get standard name from standards.json
  const getStandardName = (standardKey) => {
    const standardName = `standards.${standardKey}`
    const standard = getStandards().find((s) => s.name === standardName)
    return standard?.label || standardKey.replace(/([A-Z])/g, ' $1').trim();
  }

  // Helper function to get template label from standards API data
  const getTemplateLabel = (templateValue, templateType) => {
    if (!templateValue || !currentTemplate) return 'Unknown Template'

    // Search through all templates in the current template data
    const allTemplates = currentTemplate.standards || {}

    // Look for the template in the specific type array
    if (allTemplates[templateType] && Array.isArray(allTemplates[templateType])) {
      const template = allTemplates[templateType].find(
        (t) => t.TemplateList?.value === templateValue
      )
      if (template?.TemplateList?.label) {
        return template.TemplateList.label
      }
    }

    // If not found in the specific type, search through all template types
    for (const [key, templates] of Object.entries(allTemplates)) {
      if (Array.isArray(templates)) {
        const template = templates.find((t) => t.TemplateList?.value === templateValue)
        if (template?.TemplateList?.label) {
          return template.TemplateList.label
        }
      }
    }

    return 'Unknown Template'
  }

  // Each quarantine policy and reusable setting has its own comparison result, so each gets a row
  const getTemplateRows = {
    QuarantineTemplate: (policy) => {
      const name = policy.displayName?.value || policy.displayName
      return { standardKey: `QuarantineTemplate.${name}`, name: `Quarantine Policy: ${name}` }
    },
    ReusableSettingsTemplate: (setting) =>
      [setting.TemplateList ?? []].flat().map((template) => ({
        standardKey: `ReusableSettingsTemplate.${template.value}`,
        name: `Reusable Setting: ${template.label || template.value}`,
      })),
  }

  // Process Security Standards (everything NOT IntuneTemplates or ConditionalAccessTemplates)
  const deployedStandards = Object.entries(templateStandards)
    .filter(([key]) => key !== 'IntuneTemplate' && key !== 'ConditionalAccessTemplate')
    .flatMap(([key, value]) =>
      getTemplateRows[key]
        ? [value].flat().filter(Boolean).flatMap(getTemplateRows[key])
        : { standardKey: key, name: getStandardName(key) }
    )
    .map(({ standardKey, name }, index) => ({
      id: index + 1,
      name,
      category: 'Security Standard',
      status: getStatus(standardKey),
      lastModified: getLastRefresh(standardKey),
      standardKey,
    }))

  // Process Intune Templates
  const intunePolices = []
  ;(templateStandards.IntuneTemplate || []).forEach((template, index) => {
    console.log('Processing IntuneTemplate in policies-deployed:', template)

    // Check if this template has TemplateList-Tags (try both property formats)
    const templateListTags = template['TemplateList-Tags'] || template.TemplateListTags

    // Check if this template has TemplateList-Tags and expand them
    if (templateListTags?.value && templateListTags?.addedFields?.templates?.length > 0) {
      console.log(
        'Found TemplateList-Tags for IntuneTemplate in policies-deployed:',
        templateListTags
      )
      console.log('Templates to expand:', templateListTags.addedFields.templates)

      // Expand TemplateList-Tags into multiple template items
      templateListTags.addedFields.templates.forEach((expandedTemplate, expandedIndex) => {
        console.log('Expanding IntuneTemplate in policies-deployed:', expandedTemplate)
        const standardKey = `IntuneTemplate.${expandedTemplate.GUID}`
        const driftDisplayName = getDisplayNameFromDrift(
          standardKey,
          expandedTemplate.GUID,
          'IntuneTemplate'
        )
        const packageTagName = templateListTags.value
        const templateName =
          expandedTemplate.displayName || expandedTemplate.name || 'Unknown Template'

        intunePolices.push({
          id: intunePolices.length + 1,
          name: `${driftDisplayName || templateName} (via ${packageTagName})`,
          category: 'Intune Template',
          platform: 'Multi-Platform',
          status: getStatus(standardKey),
          lastModified: getLastRefresh(standardKey),
          assignedGroups: template.AssignTo || 'N/A',
          templateValue: expandedTemplate.GUID,
        })
      })
    } else {
      // Regular TemplateList processing
      const templateGuid = template.TemplateList?.value
      const standardKey = `IntuneTemplate.${templateGuid}`
      const driftDisplayName = getDisplayNameFromDrift(standardKey, templateGuid, 'IntuneTemplate')

      // Try multiple fallbacks for the name
      let templateName = driftDisplayName
      if (!templateName) {
        const templateLabel = getTemplateLabel(templateGuid, 'IntuneTemplate')
        if (templateLabel !== 'Unknown Template') {
          templateName = `Intune - ${templateLabel}`
        }
      }
      // If still no name, try looking up directly in intuneTemplatesApi by GUID
      if (!templateName && templateGuid && intuneTemplatesApi.data) {
        const intuneTemplate = intuneTemplatesApi.data.find((t) => t.GUID === templateGuid)
        if (intuneTemplate?.Displayname) {
          templateName = intuneTemplate.Displayname
        }
      }
      // Final fallback
      if (!templateName) {
        templateName = `Intune - ${templateGuid || 'Unknown Template'}`
      }

      intunePolices.push({
        id: intunePolices.length + 1,
        name: templateName,
        category: 'Intune Template',
        platform: 'Multi-Platform',
        status: getStatus(standardKey),
        lastModified: getLastRefresh(standardKey),
        assignedGroups: template.AssignTo || 'N/A',
        templateValue: templateGuid,
      })
    }
  })

  // Add any templates from comparison data that weren't in template standards (e.g., from tags)
  // Check for IntuneTemplate entries in comparison data
  Object.keys(comparisonData).forEach((key) => {
    if (key.startsWith('standards.IntuneTemplate.')) {
      const guid = key.replace('standards.IntuneTemplate.', '')
      // Check if this GUID is already in our list
      const alreadyExists = intunePolices.some((p) => p.templateValue === guid)
      if (!alreadyExists && comparisonData[key]?.Value === true) {
        const standardKey = `IntuneTemplate.${guid}`
        const driftDisplayName = getDisplayNameFromDrift(standardKey, guid, 'IntuneTemplate')

        intunePolices.push({
          id: intunePolices.length + 1,
          name: driftDisplayName || `Intune - ${guid}`,
          category: 'Intune Template',
          platform: 'Multi-Platform',
          status: getStatus(standardKey),
          lastModified: getLastRefresh(standardKey),
          assignedGroups: 'N/A',
          templateValue: guid,
        })
      }
    }
  })

  // Process Conditional Access Templates
  const conditionalAccessPolicies = []
  ;(templateStandards.ConditionalAccessTemplate || []).forEach((template, index) => {
    console.log('Processing ConditionalAccessTemplate in policies-deployed:', template)

    // Check if this template has TemplateList-Tags (try both property formats)
    const templateListTags = template['TemplateList-Tags'] || template.TemplateListTags

    // Check if this template has TemplateList-Tags and expand them
    if (templateListTags?.value && templateListTags?.addedFields?.templates?.length > 0) {
      console.log(
        'Found TemplateList-Tags for ConditionalAccessTemplate in policies-deployed:',
        templateListTags
      )
      console.log('Templates to expand:', templateListTags.addedFields.templates)

      // Expand TemplateList-Tags into multiple template items
      templateListTags.addedFields.templates.forEach((expandedTemplate, expandedIndex) => {
        console.log('Expanding ConditionalAccessTemplate in policies-deployed:', expandedTemplate)
        const standardKey = `ConditionalAccessTemplate.${expandedTemplate.GUID}`
        const driftDisplayName = getDisplayNameFromDrift(
          standardKey,
          expandedTemplate.GUID,
          'ConditionalAccessTemplate'
        )
        const packageTagName = templateListTags.value
        const templateName =
          expandedTemplate.displayName || expandedTemplate.name || 'Unknown Template'

        conditionalAccessPolicies.push({
          id: conditionalAccessPolicies.length + 1,
          name: `${driftDisplayName || templateName} (via ${packageTagName})`,
          state: template.state || 'Unknown',
          conditions: 'Conditional Access Policy',
          controls: 'Access Control',
          lastModified: getLastRefresh(standardKey),
          status: getStatus(standardKey),
          templateValue: expandedTemplate.GUID,
        })
      })
    } else {
      // Regular TemplateList processing
      const standardKey = `ConditionalAccessTemplate.${template.TemplateList?.value}`
      const driftDisplayName = getDisplayNameFromDrift(
        standardKey,
        template.TemplateList?.value,
        'ConditionalAccessTemplate'
      )
      const templateLabel = getTemplateLabel(
        template.TemplateList?.value,
        'ConditionalAccessTemplate'
      )

      conditionalAccessPolicies.push({
        id: conditionalAccessPolicies.length + 1,
        name: driftDisplayName || `Conditional Access - ${templateLabel}`,
        state: template.state || 'Unknown',
        conditions: 'Conditional Access Policy',
        controls: 'Access Control',
        lastModified: getLastRefresh(standardKey),
        status: getStatus(standardKey),
        templateValue: template.TemplateList?.value,
      })
    }
  })

  // Add any CA templates from comparison data that weren't in template standards
  Object.keys(comparisonData).forEach((key) => {
    if (key.startsWith('standards.ConditionalAccessTemplate.')) {
      const guid = key.replace('standards.ConditionalAccessTemplate.', '')
      // Check if this GUID is already in our list
      const alreadyExists = conditionalAccessPolicies.some((p) => p.templateValue === guid)
      if (!alreadyExists && comparisonData[key]?.Value === true) {
        const standardKey = `ConditionalAccessTemplate.${guid}`
        const driftDisplayName = getDisplayNameFromDrift(
          standardKey,
          guid,
          'ConditionalAccessTemplate'
        )

        conditionalAccessPolicies.push({
          id: conditionalAccessPolicies.length + 1,
          name: driftDisplayName || `Conditional Access - ${guid}`,
          state: 'Unknown',
          conditions: 'Conditional Access Policy',
          controls: 'Access Control',
          lastModified: getLastRefresh(standardKey),
          status: getStatus(standardKey),
          templateValue: guid,
        })
      }
    }
  })

  // Simple filter for all templates (no type filtering)
  const templateOptions = standardsApi.data
    ? standardsApi.data.map((template) => ({
        label:
          template.displayName ||
          template.templateName ||
          template.name ||
          `Template ${template.GUID}`,
        value: template.GUID,
      }))
    : []

  // Find currently selected template
  const selectedTemplateOption =
    templateId && templateOptions.length
      ? templateOptions.find((option) => option.value === templateId) || null
      : null

  // Effect to refetch APIs when templateId changes (needed for shallow routing)
  useEffect(() => {
    if (templateId) {
      comparisonApi.refetch()
      driftApi.refetch()
    }
  }, [templateId])

  const actions = createDriftManagementActions({
    templateId,
    templateType: currentTemplate?.type || 'classic',
    showEditTemplate: true,
    onRefresh: () => {
      standardsApi.refetch()
      comparisonApi.refetch()
      driftApi.refetch()
    },
    templateTenants: Array.isArray(currentTemplate?.tenantFilter)
      ? currentTemplate.tenantFilter
      : [],
    excludedTenants: Array.isArray(currentTemplate?.excludedTenants)
      ? currentTemplate.excludedTenants
      : [],
  })
  const title = 'View Deployed Policies'
  const subtitle = []

  return (
    <HeaderedTabbedLayout
      tabOptions={tabOptions}
      title={title}
      subtitle={subtitle}
      actions={actions}
      actionsData={{}}
    >
      <CippHead title="Policies and Settings Deployed" />
      <Box sx={{ py: 2 }}>
        {/* Filters Section */}
        <Stack direction="row" spacing={1} sx={{ mb: 2, alignItems: 'center' }}>
          <CippAutoComplete
            options={templateOptions}
            label="Template"
            multiple={false}
            creatable={false}
            isFetching={standardsApi.isFetching}
            defaultValue={selectedTemplateOption}
            value={selectedTemplateOption}
            onChange={(selectedTemplate) => {
              const query = { ...router.query }
              if (selectedTemplate && selectedTemplate.value) {
                query.templateId = selectedTemplate.value
              } else {
                delete query.templateId
              }
              router.replace(
                {
                  pathname: router.pathname,
                  query: query,
                },
                undefined,
                { shallow: true }
              )
            }}
            sx={{ width: 300 }}
            placeholder="Select template..."
          />
        </Stack>

        <Stack spacing={3} sx={{ pr: 2 }}>
          {/* Standards Section */}
          <Accordion defaultExpanded>
            <AccordionSummary expandIcon={<CippIcons.ExpandMore />}>
              <Box
                sx={{
                  display: "flex",
                  alignItems: "center",
                  gap: 1
                }}>
                <CippIcons.Security color="primary" />
                <Typography variant="h6">Security Standards</Typography>
                <Chip label={deployedStandards.length} size="small" color="primary" />
              </Box>
            </AccordionSummary>
            <AccordionDetails>
              <CippDataTable
                title="Security Standards"
                data={deployedStandards}
                simpleColumns={['name', 'category', 'status', 'lastModified']}
                noCard={true}
                isFetching={
                  standardsApi.isFetching || comparisonApi.isFetching || driftApi.isFetching
                }
              />
            </AccordionDetails>
          </Accordion>

          {/* Intune Policies Section */}
          <Accordion defaultExpanded>
            <AccordionSummary expandIcon={<CippIcons.ExpandMore />}>
              <Box
                sx={{
                  display: "flex",
                  alignItems: "center",
                  gap: 1
                }}>
                <CippIcons.Devices color="primary" />
                <Typography variant="h6">Intune Policies</Typography>
                <Chip label={intunePolices.length} size="small" color="primary" />
              </Box>
            </AccordionSummary>
            <AccordionDetails>
              <CippDataTable
                title="Intune Templates"
                data={intunePolices}
                simpleColumns={[
                  'name',
                  'category',
                  'platform',
                  'status',
                  'lastModified',
                  'assignedGroups',
                ]}
                noCard={true}
                isFetching={
                  standardsApi.isFetching || comparisonApi.isFetching || driftApi.isFetching
                }
              />
            </AccordionDetails>
          </Accordion>

          {/* Conditional Access Policies Section */}
          <Accordion defaultExpanded>
            <AccordionSummary expandIcon={<CippIcons.ExpandMore />}>
              <Box
                sx={{
                  display: "flex",
                  alignItems: "center",
                  gap: 1
                }}>
                <CippIcons.AdminPanelSettings color="primary" />
                <Typography variant="h6">Conditional Access Policies</Typography>
                <Chip label={conditionalAccessPolicies.length} size="small" color="primary" />
              </Box>
            </AccordionSummary>
            <AccordionDetails>
              <CippDataTable
                title="Conditional Access Templates"
                data={conditionalAccessPolicies}
                simpleColumns={[
                  'name',
                  'state',
                  'status',
                  'conditions',
                  'controls',
                  'lastModified',
                ]}
                noCard={true}
                isFetching={
                  standardsApi.isFetching || comparisonApi.isFetching || driftApi.isFetching
                }
              />
            </AccordionDetails>
          </Accordion>
        </Stack>
      </Box>
    </HeaderedTabbedLayout>
  );
}

PoliciesDeployedPage.getLayout = (page) => <DashboardLayout usesTenant={false}>{page}</DashboardLayout>

export default PoliciesDeployedPage
