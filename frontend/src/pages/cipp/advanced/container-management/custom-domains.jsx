import { CippHead } from '../../../../components/CippComponents/CippHead'
import { Container } from '@mui/material'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import tabOptions from './tabOptions'
import { CippAppServiceDomains } from '../../../../components/CippSettings/CippAppServiceDomains'

const Page = () => {
  return (
    <Container maxWidth="xl">
      <CippHead title="Custom Domains" noTenant />
      <CippAppServiceDomains />
    </Container>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
