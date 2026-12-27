import { useEffect, useRef, useState } from 'react'
import { Alert, Button, Link, Stack } from '@mui/material'
import { usePapaParse } from 'react-papaparse'
import { ApiGetCall } from '../../api/ApiCall'
import { CippIcons } from '../../utils/icon-registry'
import { getCippError } from '../../utils/get-cipp-error'
import CippFormComponent from '../CippComponents/CippFormComponent'
import { CippWizardStepButtons } from './CippWizardStepButtons'

const userLabel = (user) => `${user.displayName} (${user.userPrincipalName})`

export const CippWizardOffboardingUsers = (props) => {
  const { onNextStep, formControl, currentStep, onPreviousStep } = props
  const tenant = formControl.watch('tenantFilter')?.value
  const fileInput = useRef(null)
  const { readString } = usePapaParse()
  const [importing, setImporting] = useState(false)
  const [imports, setImports] = useState(0)
  const [result, setResult] = useState(null)
  const mounted = useRef(true)
  useEffect(() => {
    mounted.current = true
    return () => {
      mounted.current = false
    }
  }, [])

  // Own key: the picker caches the same list in pages under 'Users - <tenant>'.
  // No $count: with it the endpoint queues tenants over 8000 users and returns no rows.
  const tenantUsers = ApiGetCall({
    url: '/api/ListGraphRequest',
    queryKey: `Users - ${tenant}-csv-import`,
    waiting: false,
    data: {
      tenantFilter: tenant,
      Endpoint: 'users',
      $select: 'id,userPrincipalName,displayName',
      $top: 999,
    },
  })

  const importUsers = async (upns) => {
    const { data, error } = await tenantUsers.refetch()
    if (error) throw error
    // Leaving the step cancels the request, which resolves without data or with the old list.
    if (!mounted.current) return
    if (!Array.isArray(data?.Results)) {
      throw new Error(
        'Could not load the users of this tenant. Try the import again.'
      )
    }
    const byUpn = new Map(
      data.Results.map((user) => [user.userPrincipalName?.toLowerCase(), user])
    )
    const selected = formControl.getValues('user') ?? []
    const seen = new Set(
      selected.map((user) => String(user.value).toLowerCase())
    )
    const added = []
    const skipped = new Set()
    for (const upn of upns) {
      const key = upn.toLowerCase()
      const user = byUpn.get(key)
      if (!user) skipped.add(upn)
      else if (!seen.has(key)) {
        seen.add(key)
        added.push({ label: userLabel(user), value: user.userPrincipalName })
      }
    }
    formControl.setValue('user', [...selected, ...added], {
      shouldDirty: true,
      shouldValidate: true,
    })
    // The picker reads its value at mount only.
    setImports((count) => count + 1)
    setResult({ added: added.length, skipped: [...skipped] })
  }

  const importFile = async (event) => {
    const file = event.target.files?.[0]
    event.target.value = ''
    if (!file) return
    setResult(null)
    setImporting(true)
    try {
      const csv = await file.text()
      readString(csv, {
        header: true,
        skipEmptyLines: 'greedy',
        transformHeader: (header) => header.trim().toLowerCase(),
        complete: async ({ data, errors, meta }) => {
          try {
            if (!meta.fields?.includes('userprincipalname')) {
              throw new Error(
                'The file needs a header row with a userPrincipalName column. Download the example CSV to see the layout.'
              )
            }
            // A single-column file always reports an undetectable delimiter, so only these two.
            const broken = errors.find((error) =>
              ['Quotes', 'FieldMismatch'].includes(error.type)
            )
            if (broken) {
              // Quote errors count rows from the header, field errors from the first data row.
              const line = broken.row + (broken.type === 'Quotes' ? 1 : 2)
              throw new Error(
                `Line ${line} of the file could not be read: ${broken.message}. Nothing was imported.`
              )
            }
            const upns = data
              .map((row) => row.userprincipalname?.trim())
              .filter(Boolean)
            if (!upns.length) throw new Error('The file has no users in it.')
            await importUsers(upns)
          } catch (error) {
            setResult({ error: getCippError(error) })
          } finally {
            if (mounted.current) setImporting(false)
          }
        },
      })
    } catch (error) {
      setResult({ error: getCippError(error) })
      setImporting(false)
    }
  }

  return (
    <Stack spacing={3}>
      <label>Select the users to offboard</label>
      <CippFormComponent
        key={`${tenant ?? 'default'}-${imports}`}
        type="autoComplete"
        name="user"
        formControl={formControl}
        placeholder="Select User"
        api={{
          url: '/api/ListGraphRequest',
          dataKey: 'Results',
          tenantFilter: tenant,
          queryKey: `Users - ${tenant ?? 'default'}`,
          data: {
            Endpoint: 'users',
            manualPagination: true,
            $select: 'id,userPrincipalName,displayName',
            $count: true,
            $orderby: 'displayName',
            $top: 999,
          },
          labelField: userLabel,
          valueField: 'userPrincipalName',
        }}
        multiple={true}
        disableClearable={true}
        validators={{
          required: { value: true, message: 'This field is required' },
        }}
      />
      <Stack direction="row" spacing={2} sx={{ alignItems: 'center' }}>
        <input
          type="file"
          accept=".csv,text/csv"
          ref={fileInput}
          hidden
          onChange={importFile}
          aria-label="Users CSV"
        />
        <Button
          size="small"
          variant="outlined"
          startIcon={<CippIcons.CloudUpload />}
          onClick={() => fileInput.current?.click()}
          disabled={importing || !tenant}
        >
          {importing ? 'Importing...' : 'Import from CSV'}
        </Button>
        <Link
          href={`data:text/csv;charset=utf-8,%EF%BB%BF${encodeURIComponent('userPrincipalName\n')}`}
          download="OffboardUsers.csv"
        >
          Download Example CSV
        </Link>
      </Stack>
      {result?.error && <Alert severity="error">{result.error}</Alert>}
      {result && !result.error && (
        <Alert severity={result.skipped.length ? 'warning' : 'success'}>
          {result.added} user{result.added === 1 ? '' : 's'} added from the CSV.
          {result.skipped.length > 0 &&
            ` Skipped because they are not users in this tenant: ${result.skipped.join(', ')}`}
        </Alert>
      )}
      <CippWizardStepButtons
        currentStep={currentStep}
        onPreviousStep={onPreviousStep}
        onNextStep={onNextStep}
        nextButtonDisabled={importing}
        formControl={formControl}
      />
    </Stack>
  )
}
