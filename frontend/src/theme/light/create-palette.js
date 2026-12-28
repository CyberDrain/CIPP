import { alpha } from '@mui/material/styles';
import { error, info, neutral, orange, success, warning } from '../colors';

export const createPalette = () => {
  return {
    action: {
      active: neutral[400],
      disabled: alpha(neutral[900], 0.38),
      disabledBackground: alpha(neutral[900], 0.12),
      focus: alpha(neutral[900], 0.16),
      hover: alpha(neutral[900], 0.04),
      selected: alpha(neutral[900], 0.12)
    },
    background: {
      default: '#F4F5F7',
      paper: '#FAFBFC'
    },
    divider: alpha(neutral[400], 0.2),
    error,
    info,
    mode: 'light',
    neutral,
    primary: orange,
    success,
    text: {
      primary: neutral[900],
      secondary: neutral[500],
      disabled: alpha(neutral[900], 0.38)
    },
    warning
  };
};
