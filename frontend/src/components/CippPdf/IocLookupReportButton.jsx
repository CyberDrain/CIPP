import { useState } from 'react'
import { CippIcons } from '../../utils/icon-registry'
import {
  Box,
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  IconButton,
  Stack,
  Tooltip,
  Typography,
} from '@mui/material'
import { CippAutoComplete } from '../CippComponents/CippAutocomplete'
import { ServerPdfPane, useServerPdf } from './useServerPdf'

// One report per tenant, so each customer gets only its own result. Tenants with a finding come
// first in the picker; a tenant that is still being searched has no report yet.
export const IocLookupReportButton = ({ lookupId, tenants = [] }) => {
  const [dialogOpen, setDialogOpen] = useState(false)
  const [picked, setPicked] = useState(null)
  const options = tenants
    .filter((row) => row.Status === 'Done')
    .sort((a, b) => Boolean(b.Level) - Boolean(a.Level))
    .map((row) => ({
      label: `${row.Tenant} (${row.Level || 'Nothing found'})`,
      value: row.Tenant,
    }))
  const tenant =
    options.find((option) => option.value === picked) ?? options[0] ?? null

  const pdf = useServerPdf({
    url: `/api/ExecGetIocLookupReportPdf?Id=${encodeURIComponent(lookupId ?? '')}&tenantFilter=${encodeURIComponent(tenant?.value ?? '')}`,
    enabled: dialogOpen && !!tenant,
  })
  const handleClose = () => setDialogOpen(false)
  const fileName = `Security_Advisory_Check_${(tenant?.value || 'report').replace(/[^a-zA-Z0-9]/g, '_')}_${new Date().toISOString().split('T')[0]}.pdf`

  return (
    <>
      <Tooltip title="Generate a report for the management of one tenant">
        <span>
          <Button
            size="small"
            variant="outlined"
            startIcon={<CippIcons.PictureAsPdf />}
            onClick={() => setDialogOpen(true)}
            disabled={options.length === 0}
          >
            Executive Report
          </Button>
        </span>
      </Tooltip>

      <Dialog
        open={dialogOpen}
        onClose={handleClose}
        maxWidth="lg"
        fullWidth
        slotProps={{
          paper: { sx: { height: '90vh' } },
        }}
      >
        <DialogTitle>
          <Box
            sx={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              gap: 2,
            }}
          >
            <Typography variant="h6" component="div">
              Executive Report Preview
            </Typography>
            <Stack
              direction="row"
              spacing={1}
              sx={{ alignItems: 'center', flex: 1, justifyContent: 'flex-end' }}
            >
              <Box sx={{ width: 420, maxWidth: '100%' }}>
                <CippAutoComplete
                  fullWidth
                  multiple={false}
                  creatable={false}
                  disableClearable
                  label="Tenant"
                  placeholder="Choose a tenant"
                  options={options}
                  value={tenant}
                  onChange={(newValue) =>
                    newValue?.value && setPicked(newValue.value)
                  }
                />
              </Box>
              <IconButton onClick={handleClose} size="small">
                <CippIcons.Close />
              </IconButton>
            </Stack>
          </Box>
        </DialogTitle>
        <DialogContent dividers sx={{ p: 0 }}>
          <ServerPdfPane
            {...pdf}
            title={`Executive Report - ${tenant?.value ?? ''}`}
            errorText="The report could not be generated. Wait until this tenant has been searched and try again."
          />
        </DialogContent>
        <DialogActions>
          <Button onClick={handleClose}>Close</Button>
          <Button
            variant="contained"
            startIcon={<CippIcons.Download />}
            onClick={() => pdf.download(fileName)}
            disabled={!pdf.pdfUrl}
          >
            Download PDF
          </Button>
        </DialogActions>
      </Dialog>
    </>
  )
}

export default IocLookupReportButton
