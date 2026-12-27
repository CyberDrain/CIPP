import { useRouter } from 'next/router'
import { Box, Button, Container, Stack, SvgIcon } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { CippHead } from '../../../components/CippComponents/CippHead'
import { CippIcons } from '../../../utils/icon-registry'
import { CippCustomMenuSettings } from '../../../components/CippSettings/CippCustomMenuSettings'

const Page = () => {
  const router = useRouter()

  return (
    <>
      <CippHead title="Custom Menus" />
      <Box sx={{ flexGrow: 1 }}>
        <Container maxWidth="xl">
          <Stack spacing={1}>
            <div>
              <Button
                color="inherit"
                startIcon={
                  <SvgIcon fontSize="small">
                    <CippIcons.ArrowLeftIcon />
                  </SvgIcon>
                }
                onClick={() => router.push('/cipp/settings')}
              >
                Back
              </Button>
            </div>
            <CippCustomMenuSettings />
          </Stack>
        </Container>
      </Box>
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>{page}</DashboardLayout>
)

export default Page
