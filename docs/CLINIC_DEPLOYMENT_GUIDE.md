# CoClinic Clinic Deployment Guide

Complete guide for deploying CoClinic in a private clinic network environment.

## Table of Contents
1. [Prerequisites](#prerequisites)
2. [Network Setup](#network-setup)
3. [Server Installation](#server-installation)
4. [Configuration](#configuration)
5. [Service Startup](#service-startup)
6. [Client Device Setup](#client-device-setup)
7. [Security Configuration](#security-configuration)
8. [Backup and Recovery](#backup-and-recovery)
9. [Monitoring and Maintenance](#monitoring-and-maintenance)
10. [Troubleshooting](#troubleshooting)

## Prerequisites

### Hardware Requirements
- **Server Machine**: Windows PC with minimum 4GB RAM, 20GB storage
- **Network**: Stable local network with static IP configuration
- **Client Devices**: Android/iOS devices or web browsers

### Software Requirements
- **Docker Desktop**: Latest version for Windows
- **PowerShell**: Version 5.1 or higher
- **Flutter SDK**: For building custom client applications
- **Network**: Access to configure router/firewall settings

### Network Requirements
- **Static IP**: Server must have a static IP address
- **Local DNS**: Configure DNS or hosts file for clinic.local domain
- **Firewall**: Configure firewall to allow required ports
- **Subnet**: Dedicated subnet for clinic devices (recommended: 192.168.1.0/24)

## Network Setup

### 1. Configure Server Static IP
1. Open Network Settings on the server
2. Configure IPv4 settings:
   - IP Address: `192.168.1.100` (or your chosen IP)
   - Subnet Mask: `255.255.255.0`
   - Default Gateway: `192.168.1.1`
   - DNS Server: `192.168.1.1`

### 2. Configure DNS Resolution
Option A: Use hosts file (simple)
```powershell
# Add to C:\Windows\System32\drivers\etc\hosts
192.168.1.100 clinic.local
192.168.1.100 matrix.clinic.local
192.168.1.100 admin.clinic.local
```

Option B: Configure local DNS server (recommended for larger clinics)
- Set up DNS server on your router
- Add A records for clinic.local domain

### 3. Configure Firewall
Allow inbound traffic on required ports:
- **8008**: Matrix Synapse Server
- **8080**: LAN Admin Server (HTTPS)
- **8081**: LAN Admin Server (HTTP)
- **8082**: Push Gateway

## Server Installation

### 1. Clone Repository
```powershell
git clone <repository-url>
cd coclinic-main
```

### 2. Run Setup Script
```powershell
.\scripts\setup-clinic.ps1
```

This will:
- Create configuration file (`config/clinic-config.json`)
- Configure network settings
- Set up SSL/TLS certificates
- Configure firewall rules
- Create data directories
- Set up backup system

### 3. Edit Configuration
Edit `config/clinic-config.json` with your clinic details:

```json
{
  "clinicName": "Your Clinic Name",
  "network": {
    "serverIP": "192.168.1.100",
    "serverDomain": "clinic.local",
    "subnet": "192.168.1.0/24"
  },
  "services": {
    "matrixHomeserver": {
      "adminPassword": "CHANGE_THIS_PASSWORD"
    }
  }
}
```

**Important**: Change the default admin password immediately!

## Configuration

### 1. SSL/TLS Certificates
The setup script generates self-signed certificates automatically. For production:
- Obtain proper SSL certificates from your organization
- Update certificate paths in configuration
- Import certificates to client devices

### 2. Network Discovery
The system includes automatic network discovery:
- Clients automatically find the server on the local network
- Fallback to manual configuration if discovery fails
- Support for multiple network interfaces

### 3. Security Settings
Configure security in `config/clinic-config.json`:
```json
{
  "security": {
    "enableSSL": true,
    "firewallEnabled": true,
    "allowedIPs": ["192.168.1.0/24"],
    "enableRateLimiting": true
  }
}
```

## Service Startup

### Start All Services
```powershell
.\scripts\start-clinic-services.ps1
```

This starts:
1. Matrix Synapse Server (port 8008)
2. Push Gateway (port 8082)
3. LAN Admin Server (port 8080/8081)
4. Web Admin Panel (Chrome browser)

### Stop All Services
```powershell
.\scripts\start-clinic-services.ps1 -Stop
```

### Individual Service Control
```powershell
# Start/stop Matrix server
docker start coclinic-synapse
docker stop coclinic-synapse

# Start/stop LAN server
# Use the admin panel or manual process control
```

## Client Device Setup

### 1. Web Browser Access
1. Connect device to clinic network
2. Open browser and navigate to: `https://clinic.local:8080`
3. Accept self-signed certificate warning
4. Login with admin credentials

### 2. Mobile Application
1. Install CoClinic app on device
2. Connect to clinic network
3. App will automatically discover server
4. If discovery fails, manually configure:
   - Server: `clinic.local`
   - Port: `8008` (Matrix) or `8080` (Admin)

### 3. Desktop Application
1. Run desktop app on clinic computers
2. Configure server settings:
   - Homeserver: `https://matrix.clinic.local:8008`
   - Admin Panel: `https://admin.clinic.local:8080`

## Security Configuration

### 1. Admin Account Setup
1. Access admin panel at `https://clinic.local:8080`
2. Login with default credentials
3. **Immediately change admin password**
4. Create additional admin accounts if needed

### 2. User Management
1. Use admin panel to approve/reject user registrations
2. Set appropriate access levels
3. Monitor user activity
4. Configure password policies

### 3. Network Security
- Restrict access to clinic network only
- Configure firewall rules
- Enable IP filtering
- Monitor for unauthorized access attempts
- Regular security audits

### 4. Data Security
- Enable automatic backups
- Encrypt sensitive data
- Configure secure password storage
- Regular security updates

## Backup and Recovery

### Automatic Backups
The system automatically creates daily backups at 2:00 AM. Configure in `config/clinic-config.json`:

```json
{
  "backup": {
    "enabled": true,
    "schedule": "daily",
    "retentionDays": 30,
    "backupPath": "/backups/coclinic"
  }
}
```

### Manual Backup
```powershell
# Run backup script
.\scripts\backup-clinic.ps1
```

### Restore from Backup
```powershell
# List available backups
.\scripts\list-backups.ps1

# Restore specific backup
.\scripts\restore-backup.ps1 -BackupPath "path/to/backup.json"
```

### Disaster Recovery
1. Stop all services
2. Restore from latest backup
3. Verify data integrity
4. Restart services
5. Test functionality

## Monitoring and Maintenance

### Health Monitoring
Access health status at: `https://clinic.local:8080/health`

### Log Management
Logs are stored in `clinic-data/logs/`:
- Application logs
- Security events
- System errors
- Performance metrics

### Regular Maintenance Tasks
- **Daily**: Monitor logs and system health
- **Weekly**: Review backup status and storage
- **Monthly**: Security audit and user access review
- **Quarterly**: System updates and performance review

### Performance Monitoring
Monitor:
- Server resource usage
- Network connectivity
- Response times
- Error rates
- User activity

## Troubleshooting

### Common Issues

#### Server Not Accessible
**Problem**: Cannot access server from client devices
**Solutions**:
1. Check server is running: `docker ps`
2. Verify network connectivity: `ping clinic.local`
3. Check firewall rules
4. Verify DNS resolution
5. Check service logs

#### Registration Not Working
**Problem**: Users cannot register
**Solutions**:
1. Verify Matrix server is running
2. Check registration is enabled in Synapse config
3. Review network discovery logs
4. Test manual server configuration

#### Login Failures
**Problem**: Users cannot login after registration
**Solutions**:
1. Check if user is approved in admin panel
2. Verify Matrix account was created
3. Check password credentials
4. Review security event logs

#### SSL Certificate Errors
**Problem**: Certificate warnings in browser
**Solutions**:
1. Accept self-signed certificate for testing
2. Install proper SSL certificate for production
3. Update certificate paths in configuration
4. Check certificate validity

#### Performance Issues
**Problem**: Slow response times
**Solutions**:
1. Check server resource usage
2. Review network bandwidth
3. Optimize database queries
4. Clear old logs and backups

### Diagnostic Tools

#### Network Diagnostics
```powershell
# Run network diagnostics
.\scripts\diagnose-network.ps1
```

#### Service Status
```powershell
# Check all services
.\scripts\check-services.ps1
```

#### Log Analysis
```powershell
# Analyze recent logs
.\scripts\analyze-logs.ps1
```

### Getting Help
1. Check logs in `clinic-data/logs/`
2. Review this troubleshooting guide
3. Run diagnostic scripts
4. Contact support with diagnostic information

## Best Practices

### Security
- Use strong, unique passwords
- Regular security audits
- Keep software updated
- Monitor access logs
- Implement backup encryption

### Performance
- Regular maintenance
- Monitor resource usage
- Optimize database
- Clean old data
- Load testing for scaling

### Reliability
- Regular backups
- Disaster recovery plan
- Redundant hardware (optional)
- Monitoring and alerts
- Documentation

### User Experience
- Clear user documentation
- Training for staff
- Responsive support
- Regular communication
- Feedback collection

## Appendix

### Port Reference
- **8008**: Matrix Synapse Server
- **8080**: LAN Admin Server (HTTPS)
- **8081**: LAN Admin Server (HTTP)
- **8082**: Push Gateway
- **52784**: Web Admin Panel (Flutter)

### File Locations
- **Config**: `config/clinic-config.json`
- **Data**: `clinic-data/`
- **Backups**: `clinic-data/backups/`
- **Logs**: `clinic-data/logs/`
- **Certificates**: `certs/`

### Default Credentials
- **Admin User**: `@admin:coclinic.com`
- **Admin Password**: `admin` (CHANGE IMMEDIATELY)

### Support
For issues and questions:
- Check documentation
- Review logs
- Run diagnostics
- Contact support team

---

**Last Updated**: 2026-08-09
**Version**: 1.0.0