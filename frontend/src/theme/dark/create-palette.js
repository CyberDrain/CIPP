import { common } from '@mui/material/colors';
import { alpha } from '@mui/material/styles';
import { error, info, neutral, orange, success, warning } from '../colors';

export const createPalette = () => {
  return {
    action: {
      active: neutral[400],
      // A mid-grey at 0.38 over the disabled background is ~2:1 here, which erases icon-only
      // disabled controls; white at 0.5 keeps them readable while still reading as disabled.
      disabled: alpha(common.white, 0.5),
      disabledBackground: alpha(neutral[400], 0.12),
      focus: alpha(neutral[400], 0.16),
      hover: alpha(neutral[400], 0.04),
      selected: alpha(neutral[400], 0.12)
    },
    background: {
      default: '#0A0F18',
      paper: '#101826'
    },
    divider: neutral[800],
    error,
    info,
    mode: 'dark',
    neutral,
    primary: orange,
    success,
    text: {
      primary: common.white,
      secondary: '#97A1BA',
      disabled: alpha(common.white, 0.38)
    },
    warning
  };
};
