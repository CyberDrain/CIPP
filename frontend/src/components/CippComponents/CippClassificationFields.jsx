import { useEffect } from 'react'
import { useWatch } from 'react-hook-form'
import CippFormComponent from './CippFormComponent'

const CLASSIFICATIONS = [
  { label: 'True positive', value: 'truePositive' },
  {
    label: 'Informational, expected activity',
    value: 'informationalExpectedActivity',
  },
  { label: 'False positive', value: 'falsePositive' },
]

// Microsoft accepts different determinations for each classification
const DETERMINATIONS = {
  truePositive: [
    { label: 'Multi-stage attack', value: 'multiStagedAttack' },
    { label: 'Phishing', value: 'phishing' },
    { label: 'Malware', value: 'malware' },
    { label: 'Unwanted software', value: 'unwantedSoftware' },
    { label: 'Compromised account', value: 'compromisedAccount' },
    { label: 'Malicious user activity', value: 'maliciousUserActivity' },
    { label: 'Other', value: 'other' },
  ],
  informationalExpectedActivity: [
    { label: 'Security test', value: 'securityTesting' },
    {
      label: 'Line-of-business application',
      value: 'lineOfBusinessApplication',
    },
    { label: 'Confirmed activity', value: 'confirmedActivity' },
    { label: 'Other', value: 'other' },
  ],
  falsePositive: [
    { label: 'Not malicious', value: 'notMalicious' },
    { label: 'Not enough data to validate', value: 'notEnoughDataToValidate' },
    { label: 'Other', value: 'other' },
  ],
}

const CippDeterminationField = (props) => {
  const { formControl, name } = props
  const classification = useWatch({
    control: formControl.control,
    name: 'Classification',
  })
  const options = DETERMINATIONS[classification]

  useEffect(() => {
    const current = formControl.getValues(name)
    if (current && !options?.some((option) => option.value === current)) {
      formControl.setValue(name, null, { shouldValidate: true })
    }
  }, [classification, formControl, name, options])

  return options ? <CippFormComponent {...props} options={options} /> : null
}

export const classificationFields = ({ optional = false } = {}) => [
  {
    type: 'select',
    name: 'Classification',
    label: optional ? 'Classification (optional)' : 'Classification',
    creatable: false,
    options: CLASSIFICATIONS,
    validators: optional ? {} : { required: 'Select a classification' },
  },
  {
    type: 'select',
    name: 'Determination',
    label: 'Determination',
    component: CippDeterminationField,
    creatable: false,
    validators: {
      validate: (value, formValues) =>
        !formValues.Classification ||
        DETERMINATIONS[formValues.Classification].some(
          (option) => option.value === value
        ) ||
        'Select a determination',
    },
  },
]
