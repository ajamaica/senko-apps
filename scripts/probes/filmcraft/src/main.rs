fn main() -> Result<(), Box<dyn std::error::Error>> {
    println!(
        "{}",
        serde_json::to_string_pretty(&senko_filmcraft_probe::probe()?)?
    );
    Ok(())
}
