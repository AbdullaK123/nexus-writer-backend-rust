use crate::config::AppConfig;
use anyhow::Result;
mod config;

#[tokio::main]
async fn main() -> Result<()> {
    let config = config::AppConfig::load()?;
    config.validate()?;

    println!("Starting {} server on {}",
             config.environment,
             config.server_address()
    );

    Ok(())
}