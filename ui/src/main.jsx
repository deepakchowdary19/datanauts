import React from 'react';
import { createRoot } from 'react-dom/client';
import './styles.css';
import UserPortal from './UserPortal.jsx';
import ManagementDashboard from './ManagementDashboard.jsx';

createRoot(document.getElementById('root')).render(window.location.pathname.replace(/\/$/, '') === '/user' ? <UserPortal /> : <ManagementDashboard />);
