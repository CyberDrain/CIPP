import { useRouter } from 'next/router'
import { useForm } from 'react-hook-form'
import CippFormPage from '../../../../components/CippFormPages/CippFormPage'
import {
  CippAudienceForm,
  audienceFormDefaults,
  audienceFormToBody,
} from '../../../../components/CippFormPages/CippAudienceForm'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { ApiGetCall } from '../../../../api/ApiCall'

const Page = () => {
  const router = useRouter()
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

  return (
    <CippFormPage
      resetForm={false}
      queryKey="ListAudienceTemplates*"
      formControl={formControl}
      title="Audience"
      backButtonTitle="Audiences"
      backUrl="/identity/administration/audiences"
      postUrl="/api/AddAudienceTemplate"
      customDataformatter={(values) =>
        audienceFormToBody(values, properties.data ?? [])
      }
      // A saved audience opens for editing, so further changes update it rather than adding another.
      onSubmitResult={(result) => {
        const id = result?.Metadata?.GUID
        if (id) router.push(`/identity/administration/audiences/edit?id=${id}`)
      }}
    >
      <CippAudienceForm
        formControl={formControl}
        properties={properties.data ?? []}
        audiences={audiences.data ?? []}
      />
    </CippFormPage>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>{page}</DashboardLayout>
)

export default Page
