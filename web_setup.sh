#!/bin/bash

# ==========================================
# APACHE SERVER MANAGEMENT SUITE
# ==========================================

# --- Colors for UI ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# --- Configuration ---
WEB_ROOT="/var/www/html"
SITES_AVAILABLE="/etc/apache2/sites-available"
LOG_DIR="/var/log/apache2"

# --- Helper Functions ---

# Check if running as root
check_root() {
    if [[ $EUID -ne 0 ]]; then
       echo -e "${RED}Error: This script must be run as root.${NC}" 
       echo "Please run using: sudo ./apache_manager.sh"
       exit 1
    fi
}

pause() {
    echo ""
    read -p "Press [Enter] key to continue..."
}

print_header() {
    clear
    # Try to get IP, fallback to localhost if fails
    MY_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    [ -z "$MY_IP" ] && MY_IP="127.0.0.1"

    echo -e "${CYAN}======================================================${NC}"
    echo -e "${CYAN}      APACHE SERVER MANAGER  |  IP: $MY_IP ${NC}"
    echo -e "${CYAN}======================================================${NC}"
    echo ""
}

# --- Main Functions ---

# 1. Apache Installation
install_apache() {
    print_header
    echo -e "${YELLOW}Checking Apache Installation...${NC}"
    
    if command -v apache2 >/dev/null 2>&1; then
        echo -e "${GREEN}✓ Apache2 is already installed.${NC}"
        apache2 -v
    else
        echo -e "${RED}Apache2 is NOT installed.${NC}"
        read -p "Do you want to install it now? (y/n): " choice
        if [[ "$choice" == "y" || "$choice" == "Y" ]]; then
            echo -e "${BLUE}Updating repositories...${NC}"
            apt-get update
            echo -e "${BLUE}Installing Apache2...${NC}"
            apt-get install -y apache2
            systemctl enable apache2
            systemctl start apache2
            echo -e "${GREEN}Apache2 installed successfully!${NC}"
        else
            echo "Installation skipped."
        fi
    fi
    pause
}

# 2. Create Web Folder & Permissions
create_web_folder() {
    print_header
    echo -e "${YELLOW}--- Create New Web Directory ---${NC}"
    echo "Current folders in /var/www/:"
    ls -F /var/www/ | grep /
    echo ""
    
    read -p "Enter new folder name (e.g., myproject): " folder_name
    
    # Remove slashes to prevent path traversal
    folder_name=${folder_name//\//}
    
    FULL_PATH="/var/www/$folder_name"
    
    if [ -d "$FULL_PATH" ]; then
        echo -e "${RED}Error: Folder already exists!${NC}"
    else
        echo -e "${BLUE}Creating $FULL_PATH...${NC}"
        mkdir -p "$FULL_PATH"
        
        echo -e "${BLUE}Setting permissions (User: $SUDO_USER / Group: www-data)...${NC}"
        # Set ownership to current user (if sudo used) and www-data group
        chown -R $SUDO_USER:www-data "$FULL_PATH"
        # Set permissions: Owner R/W/X, Group R/X, Others R/X
        chmod -R 755 "$FULL_PATH"
        # Ensure sticky bit for group writing if needed (optional, keeping standard here)
        
        echo -e "${GREEN}Folder created and permissions set.${NC}"
    fi
    pause
}

# 3. Create Virtual Host Conf
setup_vhost() {
    print_header
    echo -e "${YELLOW}--- Setup Virtual Host ---${NC}"
    
    # List folders to choose from
    echo "Available Web Directories:"
    options=($(ls -d /var/www/*/ | xargs -n 1 basename))
    
    if [ ${#options[@]} -eq 0 ]; then
        echo -e "${RED}No directories found in /var/www/${NC}"
        pause
        return
    fi

    select dir in "${options[@]}"; do
        if [ -n "$dir" ]; then
            SELECTED_DIR="/var/www/$dir"
            break
        else
            echo "Invalid selection."
        fi
    done
    
    echo -e "Selected Root: ${GREEN}$SELECTED_DIR${NC}"
    read -p "Enter Domain Name (e.g., example.com): " domain_name
    read -p "Enter Administrator Email: " admin_email
    
    CONF_FILE="$SITES_AVAILABLE/$dir.conf"
    
    if [ -f "$CONF_FILE" ]; then
        echo -e "${RED}Configuration file already exists ($CONF_FILE)!${NC}"
    else
        echo -e "${BLUE}Creating configuration file ($CONF_FILE)...${NC}"
        cat > "$CONF_FILE" <<EOF
<VirtualHost *:80>
    ServerAdmin $admin_email
    ServerName $domain_name
    ServerAlias www.$domain_name
    DocumentRoot $SELECTED_DIR
    
    <Directory $SELECTED_DIR>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog \${APACHE_LOG_DIR}/error.log
    CustomLog \${APACHE_LOG_DIR}/access.log combined
</VirtualHost>
EOF
        echo -e "${GREEN}Config created at $CONF_FILE${NC}"
        
        read -p "Enable this site now? (y/n): " enable_now
        if [[ "$enable_now" == "y" || "$enable_now" == "Y" ]]; then
            a2ensite "$dir.conf"
            echo -e "${BLUE}Reloading Apache...${NC}"
            systemctl reload apache2
            echo -e "${GREEN}Site enabled!${NC}"
        fi
    fi
    pause
}

# 4. Install GoAccess
install_goaccess() {
    print_header
    echo -e "${YELLOW}--- GoAccess Installation ---${NC}"
    
    if command -v goaccess >/dev/null 2>&1; then
        echo -e "${GREEN}✓ GoAccess is already installed.${NC}"
        goaccess --version
    else
        echo -e "${BLUE}Installing GoAccess...${NC}"
        apt-get update
        apt-get install -y goaccess
        echo -e "${GREEN}GoAccess installed successfully.${NC}"
    fi
    pause
}

# 5. SSL Installation (OpenSSL or Let's Encrypt)
setup_ssl() {
    print_header
    echo -e "${YELLOW}--- SSL Certificate Setup ---${NC}"
    echo "1. Self-Signed Certificate (OpenSSL) - Good for testing/IP"
    echo "2. Let's Encrypt (Certbot) - Good for production domains"
    echo "3. Back to Main Menu"
    read -p "Select option: " ssl_choice
    
    case $ssl_choice in
        1)
            read -p "Enter Domain or IP for certificate: " cert_name
            mkdir -p /etc/apache2/ssl
            openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
                -keyout /etc/apache2/ssl/$cert_name.key \
                -out /etc/apache2/ssl/$cert_name.crt \
                -subj "/C=US/ST=State/L=City/O=Organization/CN=$cert_name"
            
            echo -e "${GREEN}Certificate created at /etc/apache2/ssl/${NC}"
            echo -e "You must now reference this in your VirtualHost config manually or create a new SSL vhost."
            ;;
        2)
            echo -e "${BLUE}Installing Certbot...${NC}"
            apt-get install -y certbot python3-certbot-apache
            echo -e "${YELLOW}Starting Certbot... (Follow the instructions on screen)${NC}"
            certbot --apache
            ;;
        *)
            echo "Cancelled."
            ;;
    esac
    pause
}

# 6. Create Site Files
create_site_file() {
    print_header
    echo -e "${YELLOW}--- Create Web Content File ---${NC}"
    
    # Select Directory
    echo "Select target directory:"
    options=($(ls -d /var/www/*/ | xargs -n 1 basename))
    
    select dir in "${options[@]}"; do
        if [ -n "$dir" ]; then
            TARGET_DIR="/var/www/$dir"
            break
        fi
    done
    
    read -p "Enter filename (default: index.html): " filename
    filename=${filename:-index.html}
    
    FULL_FILE="$TARGET_DIR/$filename"
    
    if [ -f "$FULL_FILE" ]; then
        echo -e "${RED}File already exists! Overwrite? (y/n)${NC}"
        read -p ": " overwrite
        if [[ "$overwrite" != "y" ]]; then return; fi
    fi
    
    echo -e "${BLUE}Writing boilerplate HTML...${NC}"
    cat > "$FULL_FILE" <<EOF
<!DOCTYPE html>
<html>
<head>
    <title>Welcome to $dir</title>
    <style>
        body { font-family: sans-serif; text-align: center; padding-top: 50px; background-color: #f4f4f4; }
        .container { background: white; padding: 40px; border-radius: 8px; box-shadow: 0 0 10px rgba(0,0,0,0.1); display: inline-block; }
        h1 { color: #333; }
        p { color: #666; }
    </style>
</head>
<body>
    <div class="container">
        <h1>Success!</h1>
        <p>The virtual host for <strong>$dir</strong> is working.</p>
        <p>Created by Apache Manager Script.</p>
    </div>
</body>
</html>
EOF
    
    # Fix permissions for the new file
    chown $SUDO_USER:www-data "$FULL_FILE"
    chmod 644 "$FULL_FILE"
    
    echo -e "${GREEN}File created successfully at $FULL_FILE${NC}"
    pause
}

# 7. Generate GoAccess Reports (All Sites)
generate_goaccess_reports() {
    print_header
    echo -e "${YELLOW}--- Generate GoAccess Reports (All Sites) ---${NC}"
    
    if ! command -v goaccess >/dev/null 2>&1; then
        echo -e "${RED}GoAccess is not installed. Please run Option 4 first.${NC}"
        pause
        return
    fi

    # Check if access log has data
    if [ ! -s /var/log/apache2/access.log ]; then
         echo -e "${RED}Access log is empty. Visit your site first to generate traffic.${NC}"
         pause
         return
    fi

    echo -e "${BLUE}Generating analytics for ALL detected sites...${NC}"
    echo ""

    # Loop through all directories in /var/www/
    for dir in /var/www/*/; do
        [ -d "$dir" ] || continue # Skip if not a directory
        dirname=$(basename "$dir")
        
        echo -n "Processing $dirname... "
        
        # Run GoAccess quietly
        goaccess /var/log/apache2/access.log --log-format=COMBINED -a -o "$dir/analytics.html" > /dev/null 2>&1
        
        if [ $? -eq 0 ]; then
            echo -e "${GREEN}Done${NC}"
            if [[ "$dirname" == "html" ]]; then
                echo -e "  👉 Link: ${GREEN}http://$MY_IP/analytics.html${NC}"
            else
                echo -e "  👉 Link: http://<DOMAIN_FOR_$dirname>/analytics.html"
            fi
        else
            echo -e "${RED}Failed${NC}"
        fi
        echo ""
    done
    
    echo -e "${GREEN}All reports updated successfully!${NC}"
    pause
}

# 8. Live Terminal Monitor (New)
live_terminal_monitor() {
    print_header
    echo -e "${YELLOW}--- Live GoAccess Terminal Monitor ---${NC}"
    echo "This will open the logs in real-time inside the terminal."
    echo "Press [q] or [CTRL+C] to exit the monitor and return here."
    echo ""
    read -p "Press Enter to start..."
    
    if ! command -v goaccess >/dev/null 2>&1; then
        echo -e "${RED}GoAccess is not installed. Please run Option 4 first.${NC}"
        pause
        return
    fi
    
    # Check if access log has data
    if [ ! -s /var/log/apache2/access.log ]; then
         echo -e "${RED}Access log is empty. Visit your site first to generate traffic.${NC}"
         pause
         return
    fi

    # Run GoAccess in Terminal Mode
    goaccess /var/log/apache2/access.log --log-format=COMBINED
}

# 9. Service Management
service_menu() {
    print_header
    echo -e "${YELLOW}--- Apache Service Management ---${NC}"
    echo "1. Check Status"
    echo "2. Check Syntax (configtest)"
    echo "3. Restart Apache"
    echo "4. Reload Apache (Zero downtime)"
    echo "5. Stop Apache"
    echo "6. Back"
    read -p "Select: " srv_choice
    
    case $srv_choice in
        1) systemctl status apache2 ;;
        2) apache2ctl -t ;;
        3) systemctl restart apache2 && echo -e "${GREEN}Restarted.${NC}" ;;
        4) systemctl reload apache2 && echo -e "${GREEN}Reloaded.${NC}" ;;
        5) systemctl stop apache2 && echo -e "${RED}Stopped.${NC}" ;;
        *) ;;
    esac
    pause
}

# --- Main Logic Loop ---
check_root

while true; do
    print_header
    echo -e "${GREEN}1.${NC} Check/Install Apache"
    echo -e "${GREEN}2.${NC} Create Web Folder (with Permissions)"
    echo -e "${GREEN}3.${NC} Setup Virtual Host (.conf creation)"
    echo -e "${GREEN}4.${NC} Install GoAccess (Log Analyzer)"
    echo -e "${GREEN}5.${NC} SSL Installation (OpenSSL / Let's Encrypt)"
    echo -e "${GREEN}6.${NC} Create Site Content (index.html)"
    echo -e "${GREEN}7.${NC} Update All GoAccess Reports (Static HTML)"
    echo -e "${GREEN}8.${NC} Live Terminal Monitor (Real-time)"
    echo -e "${GREEN}9.${NC} Apache Service Menu (Restart/Syntax Check)"
    echo -e "${RED}10. Exit${NC}"
    echo "------------------------------------------------------"
    read -p "Enter your choice [1-10]: " choice

    case $choice in
        1) install_apache ;;
        2) create_web_folder ;;
        3) setup_vhost ;;
        4) install_goaccess ;;
        5) setup_ssl ;;
        6) create_site_file ;;
        7) generate_goaccess_reports ;;
        8) live_terminal_monitor ;;
        9) service_menu ;;
        10) 
            echo -e "${GREEN}Goodbye!${NC}"
            exit 0 
            ;;
        *) 
            echo -e "${RED}Invalid option.${NC}" 
            sleep 1
            ;;
    esac
done
