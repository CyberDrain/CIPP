import { useState, useEffect } from 'react'
import { CippIcons } from '../../utils/icon-registry'
import {
  SpeedDial,
  SpeedDialAction,
  SpeedDialIcon,
} from '@mui/material'
import { useIsMobileLayout } from '../../hooks/use-breakpoint'

const CippSpeedDial = ({
  actions = [],
  position = { bottom: 16, right: 16 },
  icon,
}) => {
  const [speedDialOpen, setSpeedDialOpen] = useState(false)
  const [isHovering, setIsHovering] = useState(false)
  // Bottom-right belongs to page actions on mobile; help destinations live in the
  // account popover there instead (see AccountPopover's navCollapsed section). Page-action
  // FABs appear at useIsMobileLayout, so this has to hide at the same threshold or the two
  // overlap in between (a half-screen window).
  const isMobile = useIsMobileLayout()

  const handleSpeedDialClose = (event, reason) => {
    if (reason === 'toggle') {
      setSpeedDialOpen(false)
      setIsHovering(false)
      return
    }
    if (!isHovering) {
      setTimeout(() => {
        setSpeedDialOpen(false)
      }, 200)
    }
  }

  const handleMouseEnter = () => {
    setIsHovering(true)
    setSpeedDialOpen(true)
  }

  const handleMouseLeave = () => {
    setIsHovering(false)
    handleSpeedDialClose()
  }

  useEffect(() => {
    const handleClickOutside = (event) => {
      if (speedDialOpen) {
        const speedDial = document.querySelector('[aria-label="Navigation SpeedDial"]')
        if (speedDial && !speedDial.contains(event.target)) {
          setSpeedDialOpen(false)
        }
      }
    }

    document.addEventListener('click', handleClickOutside)
    return () => {
      document.removeEventListener('click', handleClickOutside)
    }
  }, [speedDialOpen])

  if (isMobile) {
    return null
  }

  return (
    <>
      <SpeedDial
        ariaLabel="Navigation SpeedDial"
        data-tutorial="speed-dial"
        sx={{
          position: 'fixed',
          ...position,
          '& .MuiFab-primary': {
            width: 46,
            height: 46,
            '&:hover': {
              backgroundColor: 'primary.dark',
            },
          },
        }}
        icon={<SpeedDialIcon icon={icon} openIcon={<CippIcons.Close />} />}
        open={speedDialOpen}
        onClose={handleSpeedDialClose}
        onOpen={() => setSpeedDialOpen(true)}
        onMouseEnter={handleMouseEnter}
        onMouseLeave={handleMouseLeave}
      >
        {actions.map((action) => (
          <SpeedDialAction
            key={action.id}
            icon={action.icon}
            slotProps={{ tooltip: { title: action.name, open: true } }}
            onClick={() => {
              if (action.onClick) {
                action.onClick()
              }
              setSpeedDialOpen(false)
            }}
            sx={{
              '&.MuiSpeedDialAction-fab': {
                backgroundColor: 'background.paper',
                '&:hover': {
                  backgroundColor: 'action.hover',
                },
              },
              '& .MuiSpeedDialAction-staticTooltipLabel': {
                cursor: 'pointer',
                whiteSpace: 'nowrap',
                marginRight: '10px',
                padding: '6px 10px',
                '&:hover': {
                  backgroundColor: 'action.hover',
                },
              },
            }}
          />
        ))}
      </SpeedDial>
    </>
  )
}

export default CippSpeedDial
