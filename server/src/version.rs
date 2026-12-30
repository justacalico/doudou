use semver::Version;

#[derive(Debug, PartialEq, Eq)]
pub enum Compatibility {
    Compatible,
    ClientNewer,
    ServerNewer,
    Incompatible,
}

pub fn compare_versions(client: &str, server: &str, minimum_client: &str) -> Compatibility {
    let Ok(client) = Version::parse(client) else {
        return Compatibility::Incompatible;
    };
    let Ok(server) = Version::parse(server) else {
        return Compatibility::Incompatible;
    };
    let Ok(minimum) = Version::parse(minimum_client) else {
        return Compatibility::Incompatible;
    };
    if client < minimum {
        return Compatibility::Incompatible;
    }
    if client.major != server.major {
        return Compatibility::Incompatible;
    }
    match client.cmp(&server) {
        std::cmp::Ordering::Equal => Compatibility::Compatible,
        std::cmp::Ordering::Greater => Compatibility::ClientNewer,
        std::cmp::Ordering::Less => Compatibility::ServerNewer,
    }
}

#[cfg(test)]
mod tests {
    use super::{compare_versions, Compatibility};

    #[test]
    fn compares_compatible_versions() {
        assert_eq!(
            compare_versions("24.1.0", "24.1.0", "24.1.0"),
            Compatibility::Compatible
        );
        assert_eq!(
            compare_versions("24.2.0", "24.1.0", "24.1.0"),
            Compatibility::ClientNewer
        );
        assert_eq!(
            compare_versions("24.0.0", "24.1.0", "24.1.0"),
            Compatibility::Incompatible
        );
        assert_eq!(
            compare_versions("25.0.0", "24.1.0", "24.1.0"),
            Compatibility::Incompatible
        );
        assert_eq!(
            compare_versions("24.0.0", "24.1.0", "24.0.0"),
            Compatibility::ServerNewer
        );
    }
}
