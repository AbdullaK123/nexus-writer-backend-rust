#!/bin/bash

# =============================================================================
# NEXUS WRITER BACKEND - DEVELOPMENT ENVIRONMENT SETUP
# =============================================================================
# This script sets up a clean development environment with fresh Docker containers

set -e  # Exit on any error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
POSTGRES_PORT=5432
REDIS_PORT=6379
POSTGRES_CONTAINER="nexus-postgres-dev"
REDIS_CONTAINER="nexus-redis-dev"
POSTGRES_USER="nexus_user"
POSTGRES_PASSWORD="nexus_dev_password_2024"
POSTGRES_DB="nexus_writer_dev"

echo -e "${BLUE}🚀 Setting up Nexus Writer development environment...${NC}"

# =============================================================================
# STEP 1: Kill processes using our ports
# =============================================================================
echo -e "\n${YELLOW}📋 Step 1: Freeing up ports...${NC}"

kill_port() {
    local port=$1
    local pids=$(lsof -ti:$port 2>/dev/null || true)
    if [ ! -z "$pids" ]; then
        echo -e "${RED}🔫 Killing processes on port $port: $pids${NC}"
        kill -9 $pids || true
        sleep 1
    else
        echo -e "${GREEN}✅ Port $port is free${NC}"
    fi
}

kill_port $POSTGRES_PORT
kill_port $REDIS_PORT

# =============================================================================
# STEP 2: Stop containers using our ports (more thorough cleanup)
# =============================================================================
echo -e "\n${YELLOW}📋 Step 2: Stopping containers using our ports...${NC}"

# Find and stop containers using PostgreSQL port
postgres_containers=$(docker ps --filter "publish=$POSTGRES_PORT" --format "{{.Names}}" 2>/dev/null || true)
if [ ! -z "$postgres_containers" ]; then
    echo -e "${RED}🛑 Stopping containers using port $POSTGRES_PORT: $postgres_containers${NC}"
    for container in $postgres_containers; do
        docker stop "$container" || true
        docker rm "$container" || true
    done
else
    echo -e "${GREEN}✅ No containers using port $POSTGRES_PORT${NC}"
fi

# Find and stop containers using Redis port
redis_containers=$(docker ps --filter "publish=$REDIS_PORT" --format "{{.Names}}" 2>/dev/null || true)
if [ ! -z "$redis_containers" ]; then
    echo -e "${RED}🛑 Stopping containers using port $REDIS_PORT: $redis_containers${NC}"
    for container in $redis_containers; do
        docker stop "$container" || true
        docker rm "$container" || true
    done
else
    echo -e "${GREEN}✅ No containers using port $REDIS_PORT${NC}"
fi

# Also clean up our specific containers if they exist
cleanup_container() {
    local container=$1
    if docker ps -a --format 'table {{.Names}}' | grep -q "^$container$"; then
        echo -e "${RED}🗑️  Removing existing $container container${NC}"
        docker stop $container >/dev/null 2>&1 || true
        docker rm $container >/dev/null 2>&1 || true
    fi
}

cleanup_container $POSTGRES_CONTAINER
cleanup_container $REDIS_CONTAINER

# =============================================================================
# STEP 3: Start fresh PostgreSQL 17 container with pgvector
# =============================================================================
echo -e "\n${YELLOW}📋 Step 3: Starting PostgreSQL 17 with pgvector...${NC}"

docker run -d \
    --name $POSTGRES_CONTAINER \
    -e POSTGRES_USER=$POSTGRES_USER \
    -e POSTGRES_PASSWORD=$POSTGRES_PASSWORD \
    -e POSTGRES_DB=$POSTGRES_DB \
    -p $POSTGRES_PORT:5432 \
    -v nexus-postgres-data:/var/lib/postgresql/data \
    pgvector/pgvector:pg17

echo -e "${GREEN}✅ PostgreSQL 17 with pgvector container started${NC}"

# =============================================================================
# STEP 4: Start fresh Redis container
# =============================================================================
echo -e "\n${YELLOW}📋 Step 4: Starting Redis...${NC}"

docker run -d \
    --name $REDIS_CONTAINER \
    -p $REDIS_PORT:6379 \
    -v nexus-redis-data:/data \
    redis:7-alpine redis-server --appendonly yes

echo -e "${GREEN}✅ Redis container started${NC}"

# =============================================================================
# STEP 5: Wait for services to be ready
# =============================================================================
echo -e "\n${YELLOW}📋 Step 5: Waiting for services to be ready...${NC}"

# Wait for PostgreSQL
echo -e "${BLUE}⏳ Waiting for PostgreSQL...${NC}"
timeout=30
counter=0
while ! docker exec $POSTGRES_CONTAINER pg_isready -U $POSTGRES_USER -d $POSTGRES_DB >/dev/null 2>&1; do
    if [ $counter -ge $timeout ]; then
        echo -e "${RED}❌ PostgreSQL failed to start within $timeout seconds${NC}"
        exit 1
    fi
    sleep 1
    counter=$((counter + 1))
    echo -n "."
done
echo -e "\n${GREEN}✅ PostgreSQL is ready${NC}"

# Wait for Redis
echo -e "${BLUE}⏳ Waiting for Redis...${NC}"
timeout=15
counter=0
while ! docker exec $REDIS_CONTAINER redis-cli ping >/dev/null 2>&1; do
    if [ $counter -ge $timeout ]; then
        echo -e "${RED}❌ Redis failed to start within $timeout seconds${NC}"
        exit 1
    fi
    sleep 1
    counter=$((counter + 1))
    echo -n "."
done
echo -e "\n${GREEN}✅ Redis is ready${NC}"

# =============================================================================
# STEP 6: Enable pgvector extension
# =============================================================================
echo -e "\n${YELLOW}📋 Step 6: Enabling pgvector extension...${NC}"

docker exec $POSTGRES_CONTAINER psql -U $POSTGRES_USER -d $POSTGRES_DB -c "CREATE EXTENSION IF NOT EXISTS vector;" >/dev/null 2>&1
echo -e "${GREEN}✅ pgvector extension enabled${NC}"

# =============================================================================
# STEP 7: Update .env file with connection details
# =============================================================================
echo -e "\n${YELLOW}📋 Step 7: Updating .env file...${NC}"

# Function to update or add a line in .env
update_env_var() {
    local var_name="$1"
    local var_value="$2"
    local env_file=".env"
    
    if [ -f "$env_file" ]; then
        # Check if the variable exists and update it, or add it
        if grep -q "^${var_name}=" "$env_file"; then
            # Variable exists, update it
            sed -i "s|^${var_name}=.*|${var_name}=${var_value}|" "$env_file"
            echo -e "${BLUE}  Updated ${var_name}${NC}"
        else
            # Variable doesn't exist, add it
            echo "${var_name}=${var_value}" >> "$env_file"
            echo -e "${BLUE}  Added ${var_name}${NC}"
        fi
    else
        # File doesn't exist, create it
        echo "${var_name}=${var_value}" > "$env_file"
        echo -e "${BLUE}  Created .env with ${var_name}${NC}"
    fi
}

# Build the DATABASE_URL
DATABASE_URL="postgresql://$POSTGRES_USER:$POSTGRES_PASSWORD@localhost:$POSTGRES_PORT/$POSTGRES_DB"

# Update essential environment variables
update_env_var "DATABASE_URL" "$DATABASE_URL"
update_env_var "APP__DATABASE__PASSWORD" "$POSTGRES_PASSWORD"
update_env_var "APP__SESSION__COOKIE_SECRET" "dev_secret_key_32_chars_minimum_length_required"

# Add commented examples if they don't exist
if [ -f .env ]; then
    if ! grep -q "APP__SERVER__PORT" .env; then
        echo "" >> .env
        echo "# Optional overrides" >> .env
        echo "# APP__SERVER__PORT=8080" >> .env
        echo -e "${BLUE}  Added optional configuration examples${NC}"
    fi
fi

echo -e "${GREEN}✅ .env file updated${NC}"

# Show current .env content for verification
echo -e "\n${BLUE}📄 Current .env file content:${NC}"
if [ -f .env ]; then
    cat .env | sed 's/^/  /'
else
    echo -e "${RED}❌ .env file not found!${NC}"
fi

# =============================================================================
# STEP 8: Install/check dependencies
# =============================================================================
echo -e "\n${YELLOW}📋 Step 8: Checking dependencies...${NC}"

# Check if sqlx-cli is installed
if ! command -v sqlx &> /dev/null; then
    echo -e "${BLUE}📦 Installing sqlx-cli...${NC}"
    cargo install sqlx-cli --features postgres
else
    echo -e "${GREEN}✅ sqlx-cli is already installed${NC}"
fi

# =============================================================================
# STEP 9: Run database migrations
# =============================================================================
echo -e "\n${YELLOW}📋 Step 9: Running database migrations...${NC}"

# Export DATABASE_URL for sqlx (available from .env but also set explicitly)
export DATABASE_URL="$DATABASE_URL"
echo -e "${BLUE}🔗 Using DATABASE_URL: $DATABASE_URL${NC}"

# Create database if it doesn't exist (sqlx database create)
echo -e "${BLUE}🗄️  Creating database...${NC}"
sqlx database create || true

# Run migrations
echo -e "${BLUE}🔄 Running migrations...${NC}"
if [ -d "migrations" ] && [ "$(ls -A migrations)" ]; then
    sqlx migrate run
    echo -e "${GREEN}✅ Migrations completed${NC}"
else
    echo -e "${YELLOW}⚠️  No migrations found${NC}"
fi

# =============================================================================
# STEP 10: Create storage directories
# =============================================================================
echo -e "\n${YELLOW}📋 Step 10: Setting up storage directories...${NC}"

mkdir -p storage/dev/{uploads,temp,logs}
echo -e "${GREEN}✅ Storage directories created${NC}"

# =============================================================================
# STEP 11: Final checks and summary
# =============================================================================
echo -e "\n${YELLOW}📋 Step 11: Final health checks...${NC}"

# Test database connection
if docker exec $POSTGRES_CONTAINER psql -U $POSTGRES_USER -d $POSTGRES_DB -c "SELECT 1;" >/dev/null 2>&1; then
    echo -e "${GREEN}✅ Database connection test passed${NC}"
else
    echo -e "${RED}❌ Database connection test failed${NC}"
    exit 1
fi

# Test pg