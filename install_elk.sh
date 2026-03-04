#!/bin/bash

# =============================================================
# ELK Stack Installer for Ubuntu
# Installs: Java, Elasticsearch, Logstash, Kibana, Filebeat
# =============================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log()    { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()   { echo -e "${YELLOW}[WARN]${NC} $1"; }
error()  { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

# Must run as root
if [[ $EUID -ne 0 ]]; then
  error "Please run this script as root: sudo bash install_elk.sh"
fi

# =============================================================
# STEP 1: System Update
# =============================================================
log "Updating system packages..."
apt-get update -y && apt-get upgrade -y

# =============================================================
# STEP 2: Install Java (OpenJDK 17)
# =============================================================
log "Installing Java (OpenJDK 17)..."
apt-get install -y openjdk-17-jdk

JAVA_VER=$(java -version 2>&1 | head -n 1)
log "Java installed: $JAVA_VER"

# =============================================================
# STEP 3: Install Dependencies
# =============================================================
log "Installing dependencies..."
apt-get install -y wget curl gnupg apt-transport-https software-properties-common

# =============================================================
# STEP 4: Add Elastic GPG Key & Repository
# =============================================================
log "Adding Elastic GPG key and repository..."
wget -qO - https://artifacts.elastic.co/GPG-KEY-elasticsearch \
  | gpg --dearmor -o /usr/share/keyrings/elasticsearch-keyring.gpg

echo "deb [signed-by=/usr/share/keyrings/elasticsearch-keyring.gpg] \
https://artifacts.elastic.co/packages/8.x/apt stable main" \
  | tee /etc/apt/sources.list.d/elastic-8.x.list

apt-get update -y

# =============================================================
# STEP 5: Install Elasticsearch
# =============================================================
log "Installing Elasticsearch..."
apt-get install -y elasticsearch

# Configure Elasticsearch - Disable SSL & Security (auto-config block)
log "Configuring Elasticsearch and disabling SSL..."

# Disable xpack security and SSL in the auto-generated config block
sed -i 's/  enabled: true/  enabled: false/g' /etc/elasticsearch/elasticsearch.yml

# Ensure top-level security is also disabled
sed -i 's/xpack.security.enabled: true/xpack.security.enabled: false/g' /etc/elasticsearch/elasticsearch.yml

# Remove any conflicting duplicate lines at bottom if they exist
sed -i '/^xpack.security.enabled: false$/d' /etc/elasticsearch/elasticsearch.yml
sed -i '/^xpack.security.http.ssl.enabled: false$/d' /etc/elasticsearch/elasticsearch.yml

# Append clean custom settings
cat >> /etc/elasticsearch/elasticsearch.yml <<EOF

# Custom settings
network.host: 0.0.0.0
http.port: 9200
xpack.security.enabled: false
xpack.security.http.ssl.enabled: false
xpack.security.transport.ssl.enabled: false
EOF

log "SSL disabled in Elasticsearch config ✓"

systemctl daemon-reload
systemctl enable elasticsearch
systemctl start elasticsearch

# Wait and verify
log "Waiting for Elasticsearch to start..."
sleep 25
if curl -s "http://localhost:9200" > /dev/null; then
  log "Elasticsearch is running on port 9200 ✓"
else
  warn "Elasticsearch may still be starting. Check: sudo journalctl -u elasticsearch -n 30 --no-pager"
fi

# =============================================================
# STEP 6: Install Kibana
# =============================================================
log "Installing Kibana..."
apt-get install -y kibana

# Configure Kibana
log "Configuring Kibana..."
cat >> /etc/kibana/kibana.yml <<EOF

# Custom settings
server.host: "0.0.0.0"
server.port: 5601
elasticsearch.hosts: ["http://localhost:9200"]
EOF

systemctl enable kibana
systemctl start kibana
log "Kibana is enabled on port 5601 ✓"

# =============================================================
# STEP 7: Install Logstash
# =============================================================
log "Installing Logstash..."
apt-get install -y logstash

# Create a sample pipeline config
log "Creating sample Logstash pipeline..."
cat > /etc/logstash/conf.d/sample.conf <<EOF
input {
  beats {
    port => 5044
  }
}

filter {
  grok {
    match => { "message" => "%{COMBINEDAPACHELOG}" }
  }
  date {
    match => [ "timestamp", "dd/MMM/yyyy:HH:mm:ss Z" ]
  }
}

output {
  elasticsearch {
    hosts => ["http://localhost:9200"]
    index => "logs-%{+YYYY.MM.dd}"
  }
  stdout { codec => rubydebug }
}
EOF

systemctl enable logstash
systemctl start logstash
log "Logstash is enabled on port 5044 ✓"

# =============================================================
# STEP 8: Install Filebeat
# =============================================================
log "Installing Filebeat..."
apt-get install -y filebeat

# Configure Filebeat to send to Logstash
log "Configuring Filebeat..."
cat > /etc/filebeat/filebeat.yml <<EOF
filebeat.inputs:
- type: log
  enabled: true
  paths:
    - /var/log/*.log
    - /var/log/syslog

output.logstash:
  hosts: ["localhost:5044"]

# Optional: send directly to Elasticsearch instead
# output.elasticsearch:
#   hosts: ["localhost:9200"]

setup.kibana:
  host: "localhost:5601"

logging.level: info
logging.to_files: true
logging.files:
  path: /var/log/filebeat
  name: filebeat
  keepfiles: 7
EOF

systemctl enable filebeat
systemctl start filebeat
log "Filebeat is enabled ✓"

# =============================================================
# DONE - Summary
# =============================================================
echo ""
echo -e "${GREEN}=============================================="
echo -e "  ELK Stack Installation Complete!"
echo -e "==============================================${NC}"
echo ""
echo -e "  ${YELLOW}Service Status:${NC}"
echo -e "  Elasticsearch : $(systemctl is-active elasticsearch)"
echo -e "  Kibana        : $(systemctl is-active kibana)"
echo -e "  Logstash      : $(systemctl is-active logstash)"
echo -e "  Filebeat      : $(systemctl is-active filebeat)"
echo ""
echo -e "  ${YELLOW}Access Points:${NC}"
echo -e "  Elasticsearch : http://localhost:9200"
echo -e "  Kibana        : http://localhost:5601"
echo -e "  Logstash      : port 5044 (Beats input)"
echo ""
echo -e "  ${YELLOW}Config Files:${NC}"
echo -e "  Elasticsearch : /etc/elasticsearch/elasticsearch.yml"
echo -e "  Kibana        : /etc/kibana/kibana.yml"
echo -e "  Logstash      : /etc/logstash/conf.d/sample.conf"
echo -e "  Filebeat      : /etc/filebeat/filebeat.yml"
echo ""
echo -e "  ${YELLOW}Useful Commands:${NC}"
echo -e "  sudo systemctl status elasticsearch"
echo -e "  sudo systemctl status kibana"
echo -e "  sudo systemctl status logstash"
echo -e "  sudo systemctl status filebeat"
echo -e "  sudo journalctl -u elasticsearch -f"
echo ""
