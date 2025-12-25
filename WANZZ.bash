#!/bin/bash

# ============================================
# AUTO INSTALL PTERODACTYL PANEL v1.0
# Untuk Ubuntu 20.04/22.04 & Debian 11/12
# ============================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

clear
echo -e "${GREEN}"
echo "╔══════════════════════════════════════════╗"
echo "║   AUTO INSTALL PTERODACTYL PANEL         ║"
echo "║   Termux to VPS Installer                ║"
echo "╚══════════════════════════════════════════╝"
echo -e "${NC}"

# ============================================
# 1. KONFIGURASI AWAL
# ============================================

echo -e "\n${YELLOW}[1/8] Konfigurasi Awal${NC}"
echo "=================================="

# Input dari user
read -p "Masukkan IP VPS: " VPS_IP
read -p "Username VPS [default: root]: " VPS_USER
VPS_USER=${VPS_USER:-root}
read -p "Port SSH [default: 22]: " SSH_PORT
SSH_PORT=${SSH_PORT:-22}
read -sp "Password VPS: " VPS_PASS
echo ""

# Domain/FQDN
read -p "Domain panel (contoh: panel.domain.com): " PANEL_DOMAIN
read -p "Email untuk SSL: " EMAIL_SSL

# MySQL Configuration
MYSQL_PASS=$(openssl rand -base64 32 | tr -dc 'a-zA-Z0-9' | head -c 16)
PANEL_URL="https://${PANEL_DOMAIN}"

# ============================================
# 2. CEK KONEKSI KE VPS
# ============================================

echo -e "\n${YELLOW}[2/8] Testing koneksi ke VPS...${NC}"
if ! ping -c 3 $VPS_IP &> /dev/null; then
    echo -e "${RED}VPS tidak dapat dijangkau!${NC}"
    exit 1
fi
echo -e "${GREEN}✓ Koneksi OK${NC}"

# ============================================
# 3. BUAT SCRIPT INSTALL UNTUK VPS
# ============================================

echo -e "\n${YELLOW}[3/8] Membuat script install di VPS...${NC}"

SSH_SCRIPT=$(cat <<EOF
#!/bin/bash
# Auto Install Script untuk VPS

set -e

echo "=== MULAI INSTALASI PTERODACTYL ==="

# Update sistem
apt update && apt upgrade -y
apt install -y curl wget sudo gnupg

# ============================================
# INSTALL DEPENDENSI
# ============================================
echo "Installing dependencies..."
apt install -y \\
    software-properties-common \\
    apt-transport-https \\
    ca-certificates \\
    lsb-release \\
    ufw \\
    nginx \\
    mariadb-server \\
    mariadb-client \\
    redis-server \\
    php8.1 \\
    php8.1-{cli,common,gd,mysql,mbstring,bcmath,xml,fpm,curl,zip} \\
    composer

# ============================================
# KONFIGURASI MYSQL
# ============================================
echo "Configuring MySQL..."
mysql -e "DELETE FROM mysql.user WHERE User='';"
mysql -e "DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost', '127.0.0.1', '::1');"
mysql -e "DROP DATABASE IF EXISTS test;"
mysql -e "DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';"
mysql -e "CREATE DATABASE panel;"
mysql -e "CREATE USER 'pterodactyl'@'127.0.0.1' IDENTIFIED BY '${MYSQL_PASS}';"
mysql -e "GRANT ALL PRIVILEGES ON panel.* TO 'pterodactyl'@'127.0.0.1' WITH GRANT OPTION;"
mysql -e "FLUSH PRIVILEGES;"

# ============================================
# INSTALL PHP COMPOSER
# ============================================
curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer

# ============================================
# INSTALL PTERODACTYL PANEL
# ============================================
echo "Installing Pterodactyl Panel..."
mkdir -p /var/www/pterodactyl
cd /var/www/pterodactyl

curl -Lo panel.tar.gz https://github.com/pterodactyl/panel/releases/latest/download/panel.tar.gz
tar -xzvf panel.tar.gz
chmod -R 755 storage/* bootstrap/cache/

cp .env.example .env
composer install --no-dev --optimize-autoloader

# Setup environment
php artisan key:generate --force

# Update .env file
sed -i "s/APP_URL=.*/APP_URL=https:\\/\\/${PANEL_DOMAIN}/" .env
sed -i "s/DB_PASSWORD=.*/DB_PASSWORD=${MYSQL_PASS}/" .env
sed -i "s/APP_TIMEZONE=.*/APP_TIMEZONE=Asia\\/Jakarta/" .env
sed -i "s/APP_LOCALE=.*/APP_LOCALE=id/" .env

php artisan p:environment:setup \\
    --author="admin@${PANEL_DOMAIN}" \\
    --url="https://${PANEL_DOMAIN}" \\
    --timezone="Asia/Jakarta" \\
    --cache="redis" \\
    --session="redis" \\
    --queue="redis" \\
    --redis-host="localhost" \\
    --redis-pass="null" \\
    --redis-port="6379" \\
    --settings-ui=true

php artisan p:environment:database \\
    --host="127.0.0.1" \\
    --port="3306" \\
    --database="panel" \\
    --username="pterodactyl" \\
    --password="${MYSQL_PASS}"

php artisan migrate --seed --force
php artisan p:user:make

# ============================================
# KONFIGURASI NGINX
# ============================================
echo "Configuring Nginx..."
cat > /etc/nginx/sites-available/pterodactyl.conf <<NGINXCONF
server {
    listen 80;
    listen [::]:80;
    server_name ${PANEL_DOMAIN};
    
    root /var/www/pterodactyl/public;
    index index.php;
    
    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }
    
    location ~ \\.php\$ {
        fastcgi_split_path_info ^(.+\\.php)(/.+)\$;
        fastcgi_pass unix:/var/run/php/php8.1-fpm.sock;
        fastcgi_index index.php;
        include fastcgi_params;
        fastcgi_param PHP_VALUE "upload_max_filesize = 100M \n post_max_size = 100M";
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_param HTTP_PROXY "";
        fastcgi_intercept_errors off;
        fastcgi_buffer_size 16k;
        fastcgi_buffers 4 16k;
        fastcgi_connect_timeout 300;
        fastcgi_send_timeout 300;
        fastcgi_read_timeout 300;
    }
    
    location ~ /\.ht {
        deny all;
    }
}
NGINXCONF

ln -sf /etc/nginx/sites-available/pterodactyl.conf /etc/nginx/sites-enabled/
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl restart nginx

# ============================================
# KONFIGURASI SSL (Let's Encrypt)
# ============================================
echo "Installing SSL..."
apt install -y certbot python3-certbot-nginx
certbot --nginx -d ${PANEL_DOMAIN} --non-interactive --agree-tos --email ${EMAIL_SSL} --redirect

# ============================================
# KONFIGURASI CRONJOB
# ============================================
echo "Setting up cronjob..."
(crontab -l 2>/dev/null; echo "* * * * * php /var/www/pterodactyl/artisan schedule:run >> /dev/null 2>&1") | crontab -

# ============================================
# KONFIGURASI QUEUE WORKER
# ============================================
echo "Setting up queue worker..."
cat > /etc/systemd/system/pteroq.service <<QWORKER
[Unit]
Description=Pterodactyl Queue Worker
After=redis-server.service

[Service]
User=www-data
Group=www-data
Restart=always
ExecStart=/usr/bin/php /var/www/pterodactyl/artisan queue:work --queue=high,standard,low --sleep=3 --tries=3

[Install]
WantedBy=multi-user.target
QWORKER

systemctl enable --now pteroq
systemctl restart pteroq

# ============================================
# FIREWALL CONFIGURATION
# ============================================
echo "Configuring firewall..."
ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow 2022/tcp  # Wings port
ufw --force enable

# ============================================
# SELESAI
# ============================================
echo "=== INSTALASI SELESAI ==="
echo "Panel URL: https://${PANEL_DOMAIN}"
echo "MySQL Password: ${MYSQL_PASS}"
echo ""
echo "Simpan informasi di atas dengan aman!"
EOF
)

# ============================================
# 4. KIRIM SCRIPT KE VPS
# ============================================

echo -e "\n${YELLOW}[4/8] Mengirim script ke VPS...${NC}"

# Simpan script lokal
echo "$SSH_SCRIPT" > install_vps.sh
chmod +x install_vps.sh

# Kirim ke VPS
sshpass -p "$VPS_PASS" scp -P $SSH_PORT -o StrictHostKeyChecking=no install_vps.sh ${VPS_USER}@${VPS_IP}:/root/

# ============================================
# 5. JALANKAN SCRIPT DI VPS
# ============================================

echo -e "\n${YELLOW}[5/8] Menjalankan instalasi di VPS...${NC}"
echo -e "${YELLOW}Ini akan memakan waktu 15-30 menit...${NC}"
echo -e "${YELLOW}Jangan tutup terminal!${NC}"

sshpass -p "$VPS_PASS" ssh -p $SSH_PORT -o StrictHostKeyChecking=no ${VPS_USER}@${VPS_IP} << EOF
    cd /root
    chmod +x install_vps.sh
    nohup ./install_vps.sh > install.log 2>&1 &
    tail -f install.log
EOF

# ============================================
# 6. INSTALL WINGS (DAEMON) OTOMATIS
# ============================================

echo -e "\n${YELLOW}[6/8] Menginstall Wings Daemon...${NC}"

WINGS_SCRIPT=$(cat <<EOF
#!/bin/bash
# Install Wings Daemon

curl -sSL https://get.docker.com/ | CHANNEL=stable bash
systemctl enable --now docker

mkdir -p /etc/pterodactyl
curl -L -o /usr/local/bin/wings "https://github.com/pterodactyl/wings/releases/latest/download/wings_linux_\$(uname -m)"
chmod u+x /usr/local/bin/wings

# Buat systemd service
cat > /etc/systemd/system/wings.service <<WINGSERVICE
[Unit]
Description=Pterodactyl Wings Daemon
After=docker.service

[Service]
User=root
WorkingDirectory=/etc/pterodactyl
LimitNOFILE=4096
PIDFile=/var/run/wings/daemon.pid
ExecStart=/usr/local/bin/wings
Restart=on-failure
StartLimitInterval=180
StartLimitBurst=30

[Install]
WantedBy=multi-user.target
WINGSERVICE

systemctl enable --now wings
EOF
)

echo "$WINGS_SCRIPT" > install_wings.sh
sshpass -p "$VPS_PASS" scp -P $SSH_PORT install_wings.sh ${VPS_USER}@${VPS_IP}:/root/
sshpass -p "$VPS_PASS" ssh -p $SSH_PORT ${VPS_USER}@${VPS_IP} "chmod +x /root/install_wings.sh && /root/install_wings.sh"

# ============================================
# 7. GENERATE SSL TOKEN
# ============================================

echo -e "\n${YELLOW}[7/8] Generate SSL token untuk Wings...${NC}"

# Generate token via SSH
SSL_TOKEN=$(sshpass -p "$VPS_PASS" ssh -p $SSH_PORT ${VPS_USER}@${VPS_IP} "cd /var/www/pterodactyl && php artisan p:location:make" | grep -oP 'token=\K[^\s]+')

echo -e "${GREEN}SSL Token: ${SSL_TOKEN}${NC}"

# ============================================
# 8. FINAL OUTPUT
# ============================================

echo -e "\n${GREEN}══════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}🎉 INSTALASI BERHASIL!${NC}"
echo -e "${GREEN}══════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "${YELLOW}📋 INFORMASI PANEL:${NC}"
echo -e "• Panel URL: ${GREEN}https://${PANEL_DOMAIN}${NC}"
echo -e "• MySQL Password: ${GREEN}${MYSQL_PASS}${NC}"
echo -e "• Wings SSL Token: ${GREEN}${SSL_TOKEN}${NC}"
echo ""
echo -e "${YELLOW}🚀 LANGKAH SELANJUTNYA:${NC}"
echo "1. Buka https://${PANEL_DOMAIN}"
echo "2. Login dengan user yang dibuat"
echo "3. Tambahkan location dan node di panel"
echo "4. Setup Wings dengan token di atas"
echo ""
echo -e "${YELLOW}⚠️  SIMPAN INFORMASI DI ATAS DENGAN AMAN!${NC}"
echo -e "${GREEN}══════════════════════════════════════════════════════════${NC}"

# ============================================
# CLEANUP
# ============================================

rm -f install_vps.sh install_wings.sh

echo -e "\n${YELLOW}📁 Log instalasi tersimpan di VPS: /root/install.log${NC}"
