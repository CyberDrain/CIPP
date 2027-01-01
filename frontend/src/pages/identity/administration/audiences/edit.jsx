import { useEffect } from 'react'
import { useRouter } from 'next/router'
import Link from 'next/link'
import { Button, Container } from '@mui/material'
import { CippIcons } from '../../../../utils/icon-registry'
import { useForm } from 'react-hook-form'
import CippFormPage from '../../../../components/CippFormPages/CippFormPage'
import {
  CippAudienceForm,
  audienceFormDefaults,
  audienceFormToBody,
  audienceToFormValues,
} from '../../../../components/CippFormPages/CippAudienceForm'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { ApiGetCall } from '../../../../api/ApiCall'

const Page = () => {
  const router = useRouter()
  const { id } = router.query
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: audienceFormDefaults,
  })
  const properties = ApiGetCall({
    url: '/api/ListAudienceProperties',
    queryKey: 'ListAudienceProperties',
  })
  const audiences = ApiGetCall({
    url: '/api/ListAudienceTemplates',
    // Not the table's key: a plain query and the table's query store different shapes.
    queryKey: 'ListAudienceTemplates-form',
  })
  const audience = (audiences.data ?? []).find((a) => a.GUID === id)

  useEffect(() => {
    if (audience && properties.isSuccess) {
      formControl.reset(
        audienceToFormValues(audience, properties.data, audiences.data)
      )
    }
  }, [
    audience,
    properties.isSuccess,
    properties.data,
    audiences.data,
    formControl,
  ])

  return (
    <>
      <Container maxWidth="lg" sx={{ mb: 1 }}>
        <Button
          component={Link}
          href="/identity/administration/audiences"
          color="inherit"
          size="small"
          startIcon={<CippIcons.ArrowBack fontSize="small" />}
        >
          Back to Audiences
        </Button>
      </Container>
      <CippFormPage
        resetForm={false}
        queryKey="ListAudienceTemplates*"
        formControl={formControl}
        title="Audience"
        formPageType="Edit"
        postUrl="/api/AddAudienceTemplate"
        isFetching={audiences.isFetching || properties.isFetching}
        customDataformatter={(values) =>
          audienceFormToBody(values, properties.data ?? [])
        }
      >
        <CippAudienceForm
          formControl={formControl}
          properties={properties.data ?? []}
          audiences={audiences.data ?? []}
          audienceId={id}
          editing
        />
      </CippFormPage>
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>{page}</DashboardLayout>
)

export default Page
