import { useEffect, useRef } from 'react'
import {
  Alert,
  Button,
  IconButton,
  Link,
  Stack,
  Tooltip,
  Typography,
} from '@mui/material'
import { Grid } from '@mui/system'
import { useFieldArray, useForm, useFormState, useWatch } from 'react-hook-form'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import { CippApiResults } from './CippApiResults'
import { ApiPostCall } from '../../api/ApiCall'
import { CippIcons } from '../../utils/icon-registry'
import starters from '../../data/DefenderDetectionRuleStarters.json'
import {
  ENTITY_OPTIONS,
  ENTITY_TYPES,
  FREQUENCY_OPTIONS,
  SEVERITY_OPTIONS,
  TACTIC_OPTIONS,
  emptyTemplateForm,
  formToTemplate,
  templateToForm,
  validTechniques,
} from '../../utils/defender-detection-rules'

export const NEW_RULE_NOTE =
  'A new rule runs at once over the last 30 days, so expect older events in its first alerts, at most 150 a run. A rule on data a tenant does not collect stays silent. Alerts show on the Incidents and Alerts pages.'

const START_OPTIONS = [
  { label: 'Blank', value: 'blank' },
  ...starters.rules.map((rule) => ({ label: rule.label, value: rule.id })),
]

const defaultValues = { startFrom: START_OPTIONS[0], ...emptyTemplateForm }

const RemoveRowButton = ({ label, onClick }) => (
  <Tooltip title={label}>
    <IconButton size="small" aria-label={label} onClick={onClick}>
      <CippIcons.DeleteOutlined fontSize="small" />
    </IconButton>
  </Tooltip>
)

const EntityColumns = ({ formControl, index }) => {
  const type = useWatch({
    control: formControl.control,
    name: `entities.${index}.type`,
  })
  return Object.entries(ENTITY_TYPES[type?.value]?.identifiers ?? {}).map(
    ([identifier, label]) => (
      <Grid key={`${type.value}-${identifier}`} size={{ md: 4, xs: 12 }}>
        <CippFormComponent
          type="textField"
          label={`${label} column`}
          name={`entities.${index}.columns.${identifier}`}
          formControl={formControl}
          disableVariables
        />
      </Grid>
    )
  )
}

export const CippDefenderDetectionRuleTemplateDrawer = ({
  visible,
  onClose,
  editData = null,
}) => {
  const isEditMode = Boolean(editData)
  const formControl = useForm({ mode: 'onChange', defaultValues })
  const { isValid } = useFormState({ control: formControl.control })
  const startFrom = useWatch({
    control: formControl.control,
    name: 'startFrom',
  })
  const tactics = useFieldArray({
    control: formControl.control,
    name: 'tactics',
  })
  const entities = useFieldArray({
    control: formControl.control,
    name: 'entities',
  })
  const details = useFieldArray({
    control: formControl.control,
    name: 'customDetails',
  })
  const starter = starters.rules.find((rule) => rule.id === startFrom?.value)

  const saveTemplate = ApiPostCall({
    relatedQueryKeys: ['ListDefenderDetectionRuleTemplates*'],
  })

  useEffect(() => {
    if (!visible || !editData) return
    formControl.reset({
      ...defaultValues,
      ...templateToForm(editData),
    })
  }, [visible, editData, formControl])

  const startKey = startFrom?.value
  const applied = useRef(defaultValues.startFrom.value)
  useEffect(() => {
    if (isEditMode || !startKey || startKey === applied.current) return
    applied.current = startKey
    const rule = starters.rules.find((item) => item.id === startKey)
    formControl.reset(
      {
        ...(rule ? templateToForm(rule.template) : emptyTemplateForm),
        startFrom: START_OPTIONS.find((option) => option.value === startKey),
      },
      { keepDefaultValues: true }
    )
    formControl.trigger()
  }, [startKey, isEditMode, formControl])

  const handleSubmit = formControl.handleSubmit((values) => {
    saveTemplate.mutate({
      url: isEditMode
        ? '/api/EditDefenderDetectionRuleTemplate'
        : '/api/AddDefenderDetectionRuleTemplate',
      data: { GUID: editData?.GUID, ...formToTemplate(values) },
    })
  })

  const handleClose = () => {
    applied.current = defaultValues.startFrom.value
    formControl.reset(defaultValues)
    saveTemplate.reset()
    onClose()
  }

  return (
    <CippOffCanvas
      title={
        isEditMode
          ? 'Edit Custom Detection Template'
          : 'Add Custom Detection Template'
      }
      visible={visible}
      onClose={handleClose}
      size="lg"
      footer={
        <Stack spacing={2}>
          <CippApiResults apiObject={saveTemplate} />
          <Stack direction="row" spacing={1}>
            <Button
              variant="contained"
              onClick={handleSubmit}
              disabled={saveTemplate.isPending || !isValid}
            >
              {saveTemplate.isPending
                ? 'Saving...'
                : isEditMode
                  ? 'Update Template'
                  : 'Save Template'}
            </Button>
            <Button variant="outlined" onClick={handleClose}>
              Close
            </Button>
          </Stack>
        </Stack>
      }
    >
      <Grid container spacing={2}>
        {!isEditMode && (
          <Grid size={{ xs: 12 }}>
            <CippFormComponent
              type="autoComplete"
              label="Start from"
              name="startFrom"
              formControl={formControl}
              multiple={false}
              creatable={false}
              disableClearable
              options={START_OPTIONS}
            />
          </Grid>
        )}
        {starter && (
          <Grid size={{ xs: 12 }}>
            <Alert severity="info">
              <Typography variant="body2">
                {starter.needs}{' '}
                <Link href={starter.source} target="_blank" rel="noreferrer">
                  {starters.attribution}
                </Link>
                .
              </Typography>
              <Typography
                variant="caption"
                component="details"
                sx={{ whiteSpace: 'pre-wrap' }}
              >
                <summary>Licence notice</summary>
                {starters.license}
              </Typography>
            </Alert>
          </Grid>
        )}

        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Rule name"
            name="displayName"
            formControl={formControl}
            disableVariables
            validators={{ required: 'Enter a rule name' }}
            helperText="The name of the rule in Defender, and of this template."
          />
        </Grid>
        <Grid size={{ md: 3, xs: 12 }}>
          <CippFormComponent
            type="autoComplete"
            label="Severity"
            name="severity"
            formControl={formControl}
            multiple={false}
            creatable={false}
            options={SEVERITY_OPTIONS}
            validators={{ required: 'Choose a severity' }}
          />
        </Grid>
        <Grid size={{ md: 3, xs: 12 }}>
          <CippFormComponent
            type="autoComplete"
            label="Runs"
            name="frequency"
            formControl={formControl}
            multiple={false}
            creatable={false}
            options={FREQUENCY_OPTIONS}
            validators={{ required: 'Choose how often it runs' }}
          />
        </Grid>

        <Grid size={{ xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Query (KQL)"
            name="queryText"
            formControl={formControl}
            multiline
            rows={10}
            disableVariables
            validators={{ required: 'Enter the query' }}
            helperText="Advanced hunting query, sent exactly as written. CIPP variables are not filled in. It must return Timestamp and ReportId from the same event, and every column you map below. A query that picks its columns, for example with project or summarize, must name them."
          />
        </Grid>

        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Alert title"
            name="alertTitle"
            formControl={formControl}
            disableVariables
            validators={{ required: 'Enter an alert title' }}
            helperText="May name up to three query columns as {{column}}, counted with the description."
          />
        </Grid>
        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Alert description"
            name="alertDescription"
            formControl={formControl}
            multiline
            rows={3}
            disableVariables
            validators={{ required: 'Enter an alert description' }}
          />
        </Grid>
        <Grid size={{ xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Recommended actions (optional)"
            name="recommendedActions"
            formControl={formControl}
            multiline
            rows={2}
            disableVariables
          />
        </Grid>

        <Grid size={{ xs: 12 }}>
          <Typography variant="subtitle2">MITRE ATT&CK</Typography>
        </Grid>
        {tactics.fields.map((row, index) => (
          <Grid key={row.id} size={{ xs: 12 }}>
            <Stack
              direction="row"
              spacing={1}
              sx={{ alignItems: 'flex-start' }}
            >
              <Grid container spacing={2} sx={{ flexGrow: 1 }}>
                <Grid size={{ md: 5, xs: 12 }}>
                  <CippFormComponent
                    type="autoComplete"
                    label="Tactic"
                    name={`tactics.${index}.tactic`}
                    formControl={formControl}
                    multiple={false}
                    creatable={false}
                    options={TACTIC_OPTIONS}
                    validators={{ required: 'Choose a tactic' }}
                  />
                </Grid>
                <Grid size={{ md: 7, xs: 12 }}>
                  <CippFormComponent
                    type="textField"
                    label="Techniques (optional)"
                    name={`tactics.${index}.techniques`}
                    formControl={formControl}
                    disableVariables
                    validators={{ validate: validTechniques }}
                  />
                </Grid>
              </Grid>
              {tactics.fields.length > 1 && (
                <RemoveRowButton
                  label="Remove tactic"
                  onClick={() => tactics.remove(index)}
                />
              )}
            </Stack>
          </Grid>
        ))}
        <Grid size={{ xs: 12 }}>
          <Button
            startIcon={<CippIcons.Add />}
            onClick={() => tactics.append({ tactic: null, techniques: '' })}
          >
            Add tactic
          </Button>
        </Grid>

        <Grid size={{ xs: 12 }}>
          <Typography variant="subtitle2">Entity mapping</Typography>
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            Which query columns name the accounts, devices or mail in an alert.
          </Typography>
        </Grid>
        {entities.fields.map((row, index) => (
          <Grid key={row.id} size={{ xs: 12 }}>
            <Stack
              direction="row"
              spacing={1}
              sx={{ alignItems: 'flex-start' }}
            >
              <Grid container spacing={2} sx={{ flexGrow: 1 }}>
                <Grid size={{ xs: 12 }}>
                  <CippFormComponent
                    type="autoComplete"
                    label="Entity"
                    name={`entities.${index}.type`}
                    formControl={formControl}
                    multiple={false}
                    creatable={false}
                    options={ENTITY_OPTIONS}
                    validators={{ required: 'Choose an entity' }}
                  />
                </Grid>
                <EntityColumns formControl={formControl} index={index} />
              </Grid>
              {entities.fields.length > 1 && (
                <RemoveRowButton
                  label="Remove entity"
                  onClick={() => entities.remove(index)}
                />
              )}
            </Stack>
          </Grid>
        ))}
        <Grid size={{ xs: 12 }}>
          <Button
            startIcon={<CippIcons.Add />}
            onClick={() => entities.append({ type: null, columns: {} })}
          >
            Add entity
          </Button>
        </Grid>

        <Grid size={{ xs: 12 }}>
          <Typography variant="subtitle2">Alert details (optional)</Typography>
        </Grid>
        {details.fields.map((row, index) => (
          <Grid key={row.id} size={{ xs: 12 }}>
            <Stack
              direction="row"
              spacing={1}
              sx={{ alignItems: 'flex-start' }}
            >
              <Grid container spacing={2} sx={{ flexGrow: 1 }}>
                <Grid size={{ md: 6, xs: 12 }}>
                  <CippFormComponent
                    type="textField"
                    label="Name on the alert"
                    name={`customDetails.${index}.name`}
                    formControl={formControl}
                    disableVariables
                    validators={{
                      required: 'Enter a name or remove the detail',
                      validate: (name) =>
                        formControl
                          .getValues('customDetails')
                          .filter((row) => row.name?.trim() === name?.trim())
                          .length < 2 || 'Use each name once',
                    }}
                  />
                </Grid>
                <Grid size={{ md: 6, xs: 12 }}>
                  <CippFormComponent
                    type="textField"
                    label="Query column"
                    name={`customDetails.${index}.column`}
                    formControl={formControl}
                    disableVariables
                    validators={{
                      required: 'Enter a column or remove the detail',
                    }}
                  />
                </Grid>
              </Grid>
              <RemoveRowButton
                label="Remove detail"
                onClick={() => details.remove(index)}
              />
            </Stack>
          </Grid>
        ))}
        <Grid size={{ xs: 12 }}>
          <Button
            startIcon={<CippIcons.Add />}
            onClick={() => details.append({ name: '', column: '' })}
          >
            Add detail
          </Button>
        </Grid>

        <Grid size={{ xs: 12 }}>
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            The template raises alerts only: it takes no automatic action and
            covers all devices. {NEW_RULE_NOTE}
          </Typography>
        </Grid>
      </Grid>
    </CippOffCanvas>
  )
}

export default CippDefenderDetectionRuleTemplateDrawer
