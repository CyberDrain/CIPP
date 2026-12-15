import { Button, Chip, SvgIcon, Typography } from '@mui/material'
import { useRouter } from 'next/router'
import { CippIcons } from '../../utils/icon-registry'
import CippButtonCard from '../CippCards/CippButtonCard'
import { ApiGetCall } from '../../api/ApiCall'

const CippCustomMenuCard = () => {
  const router = useRouter()
  const savedMenus = ApiGetCall({
    url: '/api/ExecCustomMenus',
    queryKey: 'customMenus',
  })
  const menuCount = savedMenus.data?.Results?.length ?? 0

  return (
    <CippButtonCard
      title="Custom Menus"
      cardSx={{ display: 'flex', flexDirection: 'column', height: '100%' }}
      CardButton={
        <Button
          variant="contained"
          size="small"
          startIcon={
            <SvgIcon fontSize="small">
              <CippIcons.Cog6ToothIcon />
            </SvgIcon>
          }
          onClick={() => router.push('/cipp/settings/menus')}
        >
          Configure
        </Button>
      }
    >
      <Typography variant="body2">
        Build sidebar menus that hide the pages a team does not use, and assign
        them to CIPP roles.
      </Typography>
      <Chip
        label={
          savedMenus.isLoading
            ? 'Loading...'
            : savedMenus.isError
              ? 'Failed to load'
              : `${menuCount} custom ${menuCount === 1 ? 'menu' : 'menus'}`
        }
        size="small"
        color={savedMenus.isError ? 'error' : 'primary'}
        variant="outlined"
        sx={{ mt: 1, fontWeight: 600 }}
      />
    </CippButtonCard>
  )
}

export default CippCustomMenuCard
