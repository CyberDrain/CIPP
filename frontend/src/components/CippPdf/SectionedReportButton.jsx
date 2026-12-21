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
  Paper,
  Stack,
  Switch,
  Tooltip,
  Typography,
} from '@mui/material'
import { useSettings } from '../../hooks/use-settings'
import { useBrandingQuery } from './useBrandingSettings'
import { ServerPdfPane, useServerPdf } from './useServerPdf'

// A server-rendered report PDF whose sections can be switched off before export. The summary page
// is always included; `sections` lists the rest as { key, label, description }.
export const SectionedReportButton = ({
  reportName,
  url,
  brandingKey,
  sections,
  tenantName,
  disabled = false,
  tooltip,
  errorText,
}) => {
  const [dialogOpen, setDialogOpen] = useState(false)
  const [enabled, setEnabled] = useState(() =>
    Object.fromEntries(sections.map((section) => [section.key, true]))
  )
  const tenantFilter = useSettings().currentTenant
  const { branding, ready: brandingReady } = useBrandingQuery({
    reportDefaultsOnly: true,
    waiting: dialogOpen,
  })
  const pdf = useServerPdf({
    url,
    body: {
      tenantFilter,
      sections: enabled,
      brandingPresetId: branding?.reportDefaults?.[brandingKey] ?? '',
    },
    enabled: dialogOpen && brandingReady,
  })

  const toggleSection = (key) =>
    setEnabled((current) => ({ ...current, [key]: !current[key] }))

  const fileName = `${reportName.replace(/\s+/g, '_')}_${(tenantName || 'report').replace(/[^a-zA-Z0-9]/g, '_')}_${new Date().toISOString().split('T')[0]}.pdf`

  return (
    <>
      <Tooltip title={tooltip}>
        <span>
          <Button
            size="small"
            variant="outlined"
            startIcon={<CippIcons.PictureAsPdf />}
            onClick={() => setDialogOpen(true)}
            disabled={disabled}
          >
            Export Report
          </Button>
        </span>
      </Tooltip>

      <Dialog
        open={dialogOpen}
        onClose={() => setDialogOpen(false)}
        maxWidth="xl"
        fullWidth
        slotProps={{ paper: { sx: { height: '90vh' } } }}
      >
        <DialogTitle>
          <Box
            sx={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
            }}
          >
            <Typography variant="h6" component="div">
              {reportName} - {tenantName}
            </Typography>
            <IconButton onClick={() => setDialogOpen(false)} size="small">
              <CippIcons.Close />
            </IconButton>
          </Box>
        </DialogTitle>
        <DialogContent dividers sx={{ p: 0, display: 'flex', minHeight: 0 }}>
          <Paper
            sx={{
              width: 300,
              flexShrink: 0,
              borderRadius: 0,
              borderRight: '1px solid',
              borderColor: 'divider',
              overflow: 'auto',
              p: 2,
              display: { xs: 'none', md: 'block' },
            }}
          >
            <Typography variant="subtitle1" gutterBottom>
              Report Sections
            </Typography>
            <Typography variant="body2" sx={{ color: 'text.secondary', mb: 2 }}>
              The summary page is always included.
            </Typography>
            <Stack spacing={1.5}>
              {sections.map((option) => (
                <Paper
                  key={option.key}
                  onClick={() => toggleSection(option.key)}
                  sx={{
                    p: 1.5,
                    border: '1px solid',
                    borderColor: enabled[option.key]
                      ? 'primary.main'
                      : 'divider',
                    bgcolor: enabled[option.key]
                      ? 'primary.50'
                      : 'background.paper',
                    cursor: 'pointer',
                    display: 'flex',
                    alignItems: 'center',
                  }}
                >
                  <Switch
                    checked={!!enabled[option.key]}
                    onChange={(event) => {
                      event.stopPropagation()
                      toggleSection(option.key)
                    }}
                    onClick={(event) => event.stopPropagation()}
                    color="primary"
                    size="small"
                    slotProps={{ input: { 'aria-label': option.label } }}
                  />
                  <Box sx={{ ml: 1, flexGrow: 1, minWidth: 0 }}>
                    <Typography
                      variant="subtitle2"
                      sx={{ fontWeight: 'bold', fontSize: '0.875rem' }}
                    >
                      {option.label}
                    </Typography>
                    <Typography
                      variant="caption"
                      sx={{ color: 'text.secondary', fontSize: '0.75rem' }}
                    >
                      {option.description}
                    </Typography>
                  </Box>
                </Paper>
              ))}
            </Stack>
          </Paper>
          <Box sx={{ flex: 1, minWidth: 0, height: '100%' }}>
            <ServerPdfPane
              {...pdf}
              loading={pdf.loading || !brandingReady}
              title={`${reportName} - ${tenantName}`}
              errorText={errorText}
            />
          </Box>
        </DialogContent>
        <DialogActions>
          <Button onClick={() => setDialogOpen(false)}>Close</Button>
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

export default SectionedReportButton
