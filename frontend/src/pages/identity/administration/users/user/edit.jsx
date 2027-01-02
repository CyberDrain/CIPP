import CippFormPage from '../../../../../components/CippFormPages/CippFormPage'
import { CippIcons } from '../../../../../utils/icon-registry'
import { Layout as DashboardLayout } from '../../../../../layouts/index'
import { useForm, useFormState } from 'react-hook-form'
import { useSettings } from '../../../../../hooks/use-settings'
import CippAddEditUser from '../../../../../components/CippFormPages/CippAddEditUser'
import { useRouter } from 'next/router'
import { ApiGetCall } from '../../../../../api/ApiCall'
import { useState, useEffect } from 'react'
import CippFormSkeleton from '../../../../../components/CippFormPages/CippFormSkeleton'
import { getCippLicenseTranslation } from '../../../../../utils/get-cipp-license-translation'
import { HeaderedTabbedLayout } from '../../../../../layouts/HeaderedTabbedLayout'
import tabOptions from './tabOptions'
import { CippUserSwitcher } from '../../../../../components/CippComponents/CippUserSwitcher'
import { CippCopyToClipBoard } from '../../../../../components/CippComponents/CippCopyToClipboard'
import { CippTimeAgo } from '../../../../../components/CippComponents/CippTimeAgo'
import { Button, Alert } from '@mui/material'
import { Box } from '@mui/system'
const Page = () => {
  const userSettingsDefaults = useSettings()
  const router = useRouter()
  const { userId } = router.query
  const [waiting, setWaiting] = useState(false)

  const userRequest = ApiGetCall({
    url: `/api/ListUsers?UserId=${userId}&tenantFilter=${userSettingsDefaults.currentTenant}`,
    queryKey: `ListUsers-${userId}`,
    waiting: waiting,
  })

  // The browser can still hold an older copy of this user. Wait for the read done since the page
  // opened: custom data filled in from the old copy would count as entered and be kept and saved.
  const isUserLoaded = userRequest.isSuccess && userRequest.isFetchedAfterMount

  // add useEffect to refetch user data when userId changes - also set waiting to false if userId is undefined
  useEffect(() => {
    if (userId !== undefined) {
      setWaiting(true)
      userRequest.refetch()
    } else {
      setWaiting(false)
    }
  }, [userId, waiting])

  const formControl = useForm({
    mode: 'onBlur',
    defaultValues: {
      tenantFilter: userSettingsDefaults.currentTenant,
    },
  })

  // Subscribe to dirtyFields during render — RHF's formState proxy only populates the granular
  // dirtyFields object when something observes it. Without this, formState.dirtyFields stays {}.
  const { dirtyFields } = useFormState({ control: formControl.control })

  // Start from an empty form when another user is opened, so nothing entered or shown for the
  // previous user follows along. Has to run before the effect below, which fills in the new user.
  useEffect(() => {
    formControl.reset({ tenantFilter: userSettingsDefaults.currentTenant })
  }, [userId])

  useEffect(() => {
    if (isUserLoaded) {
      const user = userRequest.data?.[0]
      //if we have userSettingsDefaults.userAttributes set, grab the .label from each userSsettingsDefaults, then set defaultAttributes.${label}.value to user.${label}
      let defaultAttributes = {}
      if (userSettingsDefaults.userAttributes) {
        userSettingsDefaults.userAttributes.forEach((attribute) => {
          defaultAttributes[attribute.label] = { Value: user?.[attribute.label] }
        })
      }

      // Use fallback for usageLocation if user's usageLocation is null/undefined
      const usageLocation = user?.usageLocation || userSettingsDefaults?.usageLocation || null

      // The user query refetches after a save. That read can land before Graph has replicated
      // the write (directory extension values in particular) and is then cached, so the values
      // the form just submitted are kept instead of being replaced by a stale copy. On first
      // load nothing has been entered yet and the fetched user wins.
      const enteredCustomData = formControl.getValues('customData')

      formControl.reset({
        ...user,
        usageLocation: usageLocation,
        defaultAttributes: defaultAttributes,
        tenantFilter: userSettingsDefaults.currentTenant,
        licenses: user.assignedLicenses.map((license) => ({
          label: getCippLicenseTranslation([license]),
          value: license.skuId,
        })),
        ...(enteredCustomData && Object.keys(enteredCustomData).length > 0
          ? { customData: enteredCustomData }
          : {}),
      })
      formControl.trigger()
    }
  }, [isUserLoaded, userRequest.data, userRequest.isLoading])

  // Profile fields where blanking the box should clear the property in Entra.
  // Only fields the user actively emptied (dirty) are reported in clearProperties so untouched-empty
  // fields and partial API callers are left alone.
  const clearableFields = [
    'givenName',
    'surname',
    'jobTitle',
    'department',
    'companyName',
    'mobilePhone',
    'streetAddress',
    'city',
    'state',
    'postalCode',
    'country',
  ]
  const formatEditUser = (values) => {
    const dirty = dirtyFields
    const isEmpty = (v) =>
      v === '' ||
      v == null ||
      (Array.isArray(v) && v.filter((x) => x !== '' && x != null).length === 0)
    // List only the fields the user actively emptied; the backend clears these explicitly.
    // We delete the blank value itself so removeEmpty keeps the payload lean (no global null preservation).
    const clearProperties = []
    ;[...clearableFields, 'businessPhones', 'otherMails'].forEach((f) => {
      if (dirty?.[f] && isEmpty(values[f])) {
        clearProperties.push(f)
        delete values[f]
      }
    })
    // Custom data has no fixed list of fields, so each emptied one is reported by its path. A field
    // without a value holds null, only one the user emptied holds an empty text.
    const emptiedPaths = (part, path) =>
      Object.entries(part ?? {}).flatMap(([key, value]) => {
        if (value === '') return [`${path}.${key}`]
        return typeof value === 'object' ? emptiedPaths(value, `${path}.${key}`) : []
      })
    clearProperties.push(...emptiedPaths(values.customData, 'customData'))
    // The form page strips empty values from what is returned here. Hand it a copy, so an emptied
    // custom data field stays empty in the form instead of being filled in again after the save.
    if (values.customData) values.customData = structuredClone(values.customData)
    if (clearProperties.length) values.clearProperties = clearProperties
    return values
  }

  // Set the title and subtitle for the layout
  const title = userRequest.isSuccess ? userRequest.data?.[0]?.displayName : 'Loading...'

  const subtitle = userRequest.isSuccess
    ? [
        {
          icon: <CippIcons.Mail />,
          text: <CippCopyToClipBoard type="chip" text={userRequest.data?.[0]?.userPrincipalName} />,
        },
        {
          icon: <CippIcons.Fingerprint />,
          text: <CippCopyToClipBoard type="chip" text={userRequest.data?.[0]?.id} />,
        },
        {
          icon: <CippIcons.CalendarIcon />,
          text: (
            <>
              Created: <CippTimeAgo data={userRequest.data?.[0]?.createdDateTime} />
            </>
          ),
        },
        {
          icon: <CippIcons.Launch />,
          text: (
            <Button
              color="muted"
              style={{ paddingLeft: 0 }}
              size="small"
              href={`https://entra.microsoft.com/${userSettingsDefaults.currentTenant}/#view/Microsoft_AAD_UsersAndTenants/UserProfileMenuBlade/~/overview/userId/${userId}`}
              target="_blank"
              rel="noopener noreferrer"
            >
              View in Entra
            </Button>
          ),
        },
      ]
    : []

  return (
    <HeaderedTabbedLayout
      tabOptions={tabOptions}
      title={title}
      titleControl={
        <CippUserSwitcher
          title={title}
          currentUserId={userId}
          tenantFilter={userSettingsDefaults.currentTenant}
        />
      }
      subtitle={subtitle}
      isFetching={userRequest.isLoading}
    >
      {userRequest.isSuccess && userRequest.data?.[0]?.onPremisesSyncEnabled && (
        <Alert severity="error" sx={{ mb: 1 }}>
          This user is synced from on-premises Active Directory. Changes should be made in the
          on-premises environment instead.
        </Alert>
      )}
      <CippFormPage
        queryKey={[`ListUsers-${userId}`, `Licenses-${userSettingsDefaults.currentTenant}`]}
        formControl={formControl}
        title={title}
        hideTitle={true}
        formPageType="Edit"
        postUrl="/api/EditUser"
        customDataformatter={formatEditUser}
      >
        {userRequest.isFetching && <CippFormSkeleton layout={[2, 1, 2, 1, 1, 1, 2, 2, 2, 2, 3]} />}
        {!userRequest.isFetching && isUserLoaded && (
          <Box sx={{ my: 2 }}>
            <CippAddEditUser
              formControl={formControl}
              userSettingsDefaults={userSettingsDefaults}
              formType="edit"
            />
          </Box>
        )}
      </CippFormPage>
    </HeaderedTabbedLayout>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout allTenantsSupport={false}>{page}</DashboardLayout>
)

export default Page
