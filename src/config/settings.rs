use serde::{Deserialize, Serialize};
use config::{Config, Environment, File, FileFormat};
use anyhow::{Context, Result};
use std::env;

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct AppConfig {
    pub environment: String,
    pub debug: bool,
    pub database: DatabaseConfig,
    pub redis: RedisConfig,
    pub server: ServerConfig,
    pub cors: CorsConfig,
    pub session: SessionConfig,
    pub logging: LoggingConfig,
    pub security: SecurityConfig,
    pub features: FeaturesConfig,
    pub external: ExternalConfig,
    pub dev_tools: DevToolsConfig,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct DatabaseConfig {
    pub host: String,
    pub port: u16,
    pub username: String,
    pub password: String,
    pub name: String,
    pub pool_size: u32,
    pub max_connections: u32,
    pub connection_timeout: u64,
    pub ssl_mode: String,
    pub auto_migrate: bool,
    pub log_queries: bool,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct RedisConfig {
    pub host: String,
    pub port: u16,
    pub password: Option<String>,
    pub database: u8,
    pub pool_size: u32,
    pub connection_timeout: u64,
    pub max_retries: u32,
    pub key_prefix: String,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct ServerConfig {
    pub host: String,
    pub port: u16,
    pub workers: u32,
    pub keep_alive: u64,
    pub client_timeout: u64,
    pub shutdown_timeout: u64,
    pub request_size_limit: String,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct CorsConfig {
    pub enabled: bool,
    pub allowed_origins: Vec<String>,
    pub allowed_methods: Vec<String>,
    pub allowed_headers: Vec<String>,
    pub expose_headers: Vec<String>,
    pub allow_credentials: bool,
    pub max_age: u64,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct SessionConfig {
    pub cookie_name: String,
    pub cookie_secret: String,
    pub cookie_secure: bool,
    pub cookie_http_only: bool,
    pub cookie_same_site: String,
    pub cookie_path: String,
    pub cookie_domain: Option<String>,
    pub session_timeout: u64,
    pub extend_on_activity: bool,
    pub cleanup_interval: u64,
    pub max_sessions_per_user: u32,
    pub sessions_table: String,
    pub cleanup_expired: bool,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct LoggingConfig {
    pub level: String,
    pub format: String,
    pub log_requests: bool,
    pub log_responses: bool,
    pub log_sql: bool,
    pub sanitize_headers: Vec<String>,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct SecurityConfig {
    pub argon2: Argon2Config,
    pub password_min_length: u8,
    pub password_require_uppercase: bool,
    pub password_require_lowercase: bool,
    pub password_require_numbers: bool,
    pub password_require_symbols: bool,
    pub rate_limiting: bool,
    pub csrf_protection: bool,
    pub csrf_cookie_name: String,
    pub max_login_attempts: u32,
    pub lockout_duration: u64,
    pub remember_me_duration: u64,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct Argon2Config {
    pub variant: String,
    pub memory_cost: u32,
    pub time_cost: u32,
    pub parallelism: u32,
    pub hash_length: u32,
    pub salt_length: u32,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct FeaturesConfig {
    pub registration_enabled: bool,
    pub email_verification: bool,
    pub password_reset: bool,
    pub remember_me: bool,
    pub concurrent_session_limit: bool,
    pub session_activity_tracking: bool,
    pub password_strength_meter: bool,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct ExternalConfig {
    pub email_service: EmailServiceConfig,
    pub storage: StorageConfig,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct EmailServiceConfig {
    pub provider: String,
    pub from_address: String,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct StorageConfig {
    pub provider: String,
    pub base_path: String,
    pub max_file_size: String,
}

#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct DevToolsConfig {
    pub hot_reload: bool,
    pub api_docs: bool,
    pub profiler: bool,
    pub query_inspector: bool,
    pub session_inspector: bool,
    pub password_test_mode: bool,
}

impl AppConfig {
    /// Load configuration from YAML files and environment variables
    pub fn load() -> Result<Self> {
        let environment = env::var("APP_ENV").unwrap_or_else(|_| "development".into());

        let config = Config::builder()
            // Load base configuration from environments directory
            .add_source(
                File::with_name("environments/default")
                    .format(FileFormat::Yaml)
                    .required(false)
            )

            // Load environment-specific configuration
            .add_source(
                File::with_name(&format!("environments/{}", environment))
                    .format(FileFormat::Yaml)
                    .required(true)
            )

            // Load local overrides (gitignored)
            .add_source(
                File::with_name("environments/local")
                    .format(FileFormat::Yaml)
                    .required(false)
            )

            // Override with environment variables
            .add_source(
                Environment::with_prefix("APP")
                    .separator("__")
                    .try_parsing(true)
            )

            .build()
            .context("Failed to build configuration")?;

        config
            .try_deserialize()
            .context("Failed to deserialize configuration")
    }

    /// Get the complete database connection URL
    pub fn database_url(&self) -> String {
        format!(
            "postgres://{}:{}@{}:{}/{}",
            self.database.username,
            self.database.password,
            self.database.host,
            self.database.port,
            self.database.name
        )
    }

    /// Get the complete Redis connection URL
    pub fn redis_url(&self) -> String {
        match &self.redis.password {
            Some(password) => format!(
                "redis://:{}@{}:{}/{}",
                password, self.redis.host, self.redis.port, self.redis.database
            ),
            None => format!(
                "redis://{}:{}/{}",
                self.redis.host, self.redis.port, self.redis.database
            ),
        }
    }

    /// Check if we're running in development mode
    pub fn is_development(&self) -> bool {
        self.environment == "development"
    }

    /// Check if we're running in production mode
    pub fn is_production(&self) -> bool {
        self.environment == "production"
    }

    /// Get the server bind address
    pub fn server_address(&self) -> String {
        format!("{}:{}", self.server.host, self.server.port)
    }

    /// Validate critical configuration values
    pub fn validate(&self) -> Result<()> {
        // Validate cookie secret length
        if self.session.cookie_secret.len() < 32 {
            anyhow::bail!("Cookie secret must be at least 32 characters long");
        }

        // Validate database connection parameters
        if self.database.host.is_empty() {
            anyhow::bail!("Database host cannot be empty");
        }

        if self.database.name.is_empty() {
            anyhow::bail!("Database name cannot be empty");
        }

        // Validate Argon2 parameters
        if self.security.argon2.memory_cost < 1024 {
            anyhow::bail!("Argon2 memory cost too low (minimum 1024 KiB)");
        }

        if self.security.argon2.time_cost < 1 {
            anyhow::bail!("Argon2 time cost too low (minimum 1)");
        }

        // Validate server configuration
        if self.server.port == 0 {
            anyhow::bail!("Server port cannot be 0");
        }

        Ok(())
    }
}