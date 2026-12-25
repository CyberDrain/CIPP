import { useEffect } from 'react'
import {
  Alert,
  Button,
  Checkbox,
  FormControlLabel,
  Stack,
  Typography,
} from '@mui/material'
import { Grid } from '@mui/system'
import { Controller, useForm, useFormState, useWatch } from 'react-hook-form'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import { CippApiResults } from './CippApiResults'
import { ApiPostCall } from '../../api/ApiCall'
import {
  DEFENDER_INDICATOR_TYPES,
  SEVERITY_OPTIONS,
  actionLabel,
  allowEffect,
  plural,
  splitValues,
} from '../../utils/defender-indicators'

const EVERY_TENANT = 'every tenant this template is deployed to'

const NOT_REAPPLIED =
  'Changing only this does not update indicators already created; CIPP uses it the next time it adds a value.'

const defaultValues = {
  templateName: '',
  IndicatorType: '',
  Values: '',
  Action: '',
  Title: '',
  Description: '',
  Severity: null,
  acknowledgeAllow: false,
}

export const CippDefenderIndicatorTemplateDrawer = ({
  visible,
  onClose,
  editData = null,
}) => {
  const isEditMode = Boolean(editData)
  const formControl = useForm({ mode: 'onChange', defaultValues })
  const { isValid } = useFormState({ control: formControl.control })

  const indicatorType = useWatch({
    control: formControl.control,
    name: 'IndicatorType',
  })
  const action = useWatch({ control: formControl.control, name: 'Action' })
  const valuesText = useWatch({ control: formControl.control, name: 'Values' })
  const acknowledged = useWatch({
    control: formControl.control,
    name: 'acknowledgeAllow',
  })

  const saveTemplate = ApiPostCall({
    relatedQueryKeys: ['ListDefenderIndicatorTemplates*'],
  })

  const typeInfo = DEFENDER_INDICATOR_TYPES[indicatorType]
  const valueCount = splitValues(valuesText).length
  const isAllow = action === 'Allowed'

  useEffect(() => {
    if (!visible || !editData) return
    formControl.reset({
      templateName: editData.templateName ?? '',
      IndicatorType: editData.indicatorType ?? '',
      Values: [editData.values ?? []].flat().join('\n'),
      Action: editData.action ?? '',
      Title: editData.title ?? '',
      Description: editData.description ?? '',
      Severity: editData.severity
        ? { label: editData.severity, value: editData.severity }
        : null,
      acknowledgeAllow: false,
    })
  }, [visible, editData, formControl])

  useEffect(() => {
    formControl.setValue('acknowledgeAllow', false)
  }, [valuesText, indicatorType, action, formControl])

  useEffect(() => {
    if (action && typeInfo && !typeInfo.actions.includes(action)) {
      formControl.setValue('Action', '', { shouldValidate: true })
    }
  }, [action, typeInfo, formControl])

  const handleSubmit = formControl.handleSubmit((values) => {
    if (isAllow && values.acknowledgeAllow !== true) return
    saveTemplate.mutate({
      url: isEditMode
        ? '/api/EditDefenderIndicatorTemplate'
        : '/api/AddDefenderIndicatorTemplate',
      data: {
        GUID: editData?.GUID,
        templateName: values.templateName,
        IndicatorType: values.IndicatorType,
        Values: splitValues(values.Values),
        Action: values.Action,
        Title: values.Title,
        Description: values.Description || undefined,
        Severity: values.Severity?.value ?? undefined,
        acknowledgeAllow: isAllow && values.acknowledgeAllow === true,
      },
    })
  })

  const handleClose = () => {
    formControl.reset(defaultValues)
    saveTemplate.reset()
    onClose()
  }

  return (
    <CippOffCanvas
      title={
        isEditMode
          ? 'Edit Defender Indicator Template'
          : 'Add Defender Indicator Template'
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
              disabled={
                saveTemplate.isPending ||
                !isValid ||
                (isAllow && acknowledged !== true)
              }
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
        <Grid size={{ xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Template name"
            name="templateName"
            formControl={formControl}
            disableVariables
            validators={{ required: 'Enter a template name' }}
          />
        </Grid>

        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="radio"
            label="Indicator type"
            name="IndicatorType"
            formControl={formControl}
            disabled={isEditMode}
            helperText={
              isEditMode
                ? 'The type cannot be changed. Create a new template for another type.'
                : undefined
            }
            options={Object.entries(DEFENDER_INDICATOR_TYPES).map(
              ([value, info]) => ({ label: info.label, value })
            )}
            validators={{ required: 'Choose an indicator type' }}
          />
        </Grid>

        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="radio"
            label="Action"
            name="Action"
            formControl={formControl}
            helperText={
              typeInfo
                ? undefined
                : 'Choose an indicator type to see the actions Defender supports for it.'
            }
            options={(typeInfo?.actions ?? []).map((value) => ({
              label: actionLabel(indicatorType, value),
              value,
            }))}
            validators={{ required: 'Choose an action' }}
          />
        </Grid>

        <Grid size={{ xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Values"
            name="Values"
            formControl={formControl}
            multiline
            rows={8}
            disableVariables
            validators={{
              required: isEditMode ? false : 'Enter at least one value',
              validate: (text) =>
                splitValues(text).length <= 500 || 'Enter at most 500 values',
            }}
            helperText={[
              'One value per line, up to 500.',
              typeInfo ? `Each value is ${typeInfo.example}.` : null,
              isEditMode
                ? 'Leave empty to take back every indicator this template created: the next baseline run that remediates removes them.'
                : null,
            ]
              .filter(Boolean)
              .join(' ')}
          />
        </Grid>

        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Title"
            name="Title"
            formControl={formControl}
            disableVariables
            validators={{ required: 'Enter a title' }}
            helperText={`Shown as the indicator's title in Defender and in alerts. ${NOT_REAPPLIED}`}
          />
        </Grid>

        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="textField"
            label="Note (optional)"
            name="Description"
            formControl={formControl}
            disableVariables
            helperText={`Saved in Defender after the CIPP template mark. ${NOT_REAPPLIED}`}
          />
        </Grid>

        <Grid size={{ md: 6, xs: 12 }}>
          <CippFormComponent
            type="autoComplete"
            label="Alert severity (optional)"
            name="Severity"
            formControl={formControl}
            multiple={false}
            creatable={false}
            options={SEVERITY_OPTIONS}
            helperText={NOT_REAPPLIED}
          />
        </Grid>

        <Grid size={{ xs: 12 }}>
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            The baseline adds the values a tenant is missing and removes only
            the indicators this template created. It never changes an indicator
            added by hand, and adds nothing for a value that already has one
            with another action or for some device groups only. IP addresses,
            URLs and domains need network protection in block mode on the
            devices; files need file hash computation turned on. Indicators from
            a template do not expire.
          </Typography>
        </Grid>

        {isAllow && (
          <Grid size={{ xs: 12 }}>
            <Alert severity="warning">
              <Typography variant="body2">
                {allowEffect(indicatorType, EVERY_TENANT)}
              </Typography>
              <Controller
                name="acknowledgeAllow"
                control={formControl.control}
                render={({ field }) => (
                  <FormControlLabel
                    control={
                      <Checkbox
                        checked={field.value === true}
                        onChange={(event) =>
                          field.onChange(event.target.checked)
                        }
                      />
                    }
                    label={`I understand that Defender will trust ${plural(
                      valueCount,
                      'value'
                    )} on ${EVERY_TENANT}.`}
                  />
                )}
              />
            </Alert>
          </Grid>
        )}
      </Grid>
    </CippOffCanvas>
  )
}

export default CippDefenderIndicatorTemplateDrawer
