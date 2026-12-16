import { useRouter } from 'next/router'
import {
  Box,
  Button,
  Container,
  Stack,
  SvgIcon,
  Typography,
} from '@mui/material'
import { CippIcons } from '../../../../utils/icon-registry'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { CippHead } from '../../../../components/CippComponents/CippHead'
import CippBecRemediationDefaults from '../../../../components/CippSettings/CippBecRemediationDefaults'

const Page = () => {
  const router = useRouter()
  return (
    <>
      <CippHead title="BEC Remediation Defaults" noTenant />
      <Box sx={{ flexGrow: 1 }}>
        <Container maxWidth="lg">
          <Stack spacing={2}>
            <Stack
              direction="row"
              spacing={2}
              useFlexGap
              sx={{
                flexWrap: 'wrap',
                justifyContent: 'space-between',
                alignItems: 'center',
              }}
            >
              <Typography variant="h4">BEC Remediation Defaults</Typography>
              <Button
                size="small"
                startIcon={
                  <SvgIcon fontSize="small">
                    <CippIcons.ArrowLeftIcon />
                  </SvgIcon>
                }
                onClick={() => router.push('/cipp/settings')}
              >
                Settings
              </Button>
            </Stack>
            <CippBecRemediationDefaults />
          </Stack>
        </Container>
      </Box>
    </>
  )
}

Page.getLayout = (page) => <DashboardLayout usesTenant={false}>{page}</DashboardLayout>

export default Page
