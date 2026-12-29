//! Which addresses may be used.

use std::net::{IpAddr, Ipv4Addr, SocketAddr};

use url::{Host, Url};

use crate::Result;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Place {
    /// Anywhere, over https.
    Secure,
    /// http on this PC, by a name that cannot mean another one.
    ThisPc,
    /// Any other http. Others on the network could read it.
    Network,
}

pub struct Checked {
    pub url: Url,
    pub place: Place,
    /// For http: the addresses that were checked. The request goes to these, not to the result of another lookup.
    pub pinned: Vec<SocketAddr>,
}

pub fn parse(typed: &str) -> Result<Url> {
    let typed = typed.trim();
    let mut url = Url::parse(typed)
        .ok()
        .filter(|u| matches!(u.scheme(), "http" | "https") && u.host_str().is_some())
        .ok_or("Enter a full address, such as https://api.openai.com/v1.")?;
    if !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return Err(
            "Use an address without a user name, password, ? or #. The key has its own field."
                .into(),
        );
    }
    let path = url.path().trim_end_matches('/');
    let path = path.strip_suffix("/chat/completions").unwrap_or(path);
    // People often enter only the host. The API is nearly always here.
    let path = if path.is_empty() { "/v1" } else { path }.to_string();
    url.set_path(&path);
    Ok(url)
}

/// `None`: on the internet, or an address that is no service.
fn place_of(ip: IpAddr) -> Option<Place> {
    let private = match ip {
        IpAddr::V4(v4) => is_private(v4),
        IpAddr::V6(v6) => match v6.to_ipv4_mapped() {
            Some(v4) => return place_of(v4.into()),
            None => (v6.segments()[0] & 0xfe00) == 0xfc00,
        },
    };
    if ip.is_loopback() {
        Some(Place::ThisPc)
    } else {
        private.then_some(Place::Network)
    }
}

/// With 100.64.0.0/10, which private networks between PCs, such as Tailscale, use.
fn is_private(ip: Ipv4Addr) -> bool {
    let [a, b, ..] = ip.octets();
    ip.is_private() || (a == 100 && (64..128).contains(&b))
}

/// `localhost`, or a loopback address as a number. Any other name could mean this PC today and another one tomorrow.
fn names_this_pc(url: &Url) -> bool {
    match url.host() {
        Some(Host::Domain(name)) => name == "localhost",
        Some(Host::Ipv4(ip)) => ip.is_loopback(),
        Some(Host::Ipv6(ip)) => ip.is_loopback(),
        None => false,
    }
}

pub async fn check(url: Url) -> Result<Checked> {
    if url.scheme() == "https" {
        return Ok(Checked {
            url,
            place: Place::Secure,
            pinned: Vec::new(),
        });
    }
    let lookup = url.clone();
    let pinned = tokio::task::spawn_blocking(move || lookup.socket_addrs(|| None))
        .await
        .map_err(|e| e.to_string())?
        .ok()
        .filter(|found| !found.is_empty())
        .ok_or_else(|| format!("{} cannot be found. Check the address.", super::host(&url)))?;
    let place = decide(&url, &pinned)
        .ok_or("http is only allowed on this PC or your own network. Use an https address.")?;
    Ok(Checked { url, place, pinned })
}

fn decide(url: &Url, found: &[SocketAddr]) -> Option<Place> {
    let places: Vec<Place> = found
        .iter()
        .map(|a| place_of(a.ip()))
        .collect::<Option<_>>()?;
    if !names_this_pc(url) {
        return Some(Place::Network);
    }
    // "localhost" that leads elsewhere is a mistake or a trick.
    places
        .iter()
        .all(|p| *p == Place::ThisPc)
        .then_some(Place::ThisPc)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_up_what_people_type() {
        for (typed, url) in [
            (" https://api.openai.com/v1/ ", "https://api.openai.com/v1"),
            ("https://gateway.example", "https://gateway.example/v1"),
            ("http://localhost:11434/", "http://localhost:11434/v1"),
            (
                "https://x.example/openai/v1/chat/completions",
                "https://x.example/openai/v1",
            ),
        ] {
            assert_eq!(parse(typed).unwrap().as_str(), url);
        }
    }

    #[test]
    fn refuses_what_is_no_plain_web_address() {
        for typed in [
            "",
            "api.openai.com",
            "ftp://x.example",
            "file:///c:/x",
            "https://me:secret@x.example",
            "https://x.example/v1?key=1",
            "https://x.example/#a",
        ] {
            assert!(parse(typed).is_err(), "{typed}");
        }
    }

    #[test]
    fn tells_this_pc_a_private_network_and_the_internet_apart() {
        let place = |ip: &str| place_of(ip.parse().unwrap());
        for ip in ["127.0.0.1", "127.8.0.1", "::1", "::ffff:127.0.0.1"] {
            assert_eq!(place(ip), Some(Place::ThisPc), "{ip}");
        }
        for ip in [
            "10.0.0.5",
            "172.16.1.1",
            "192.168.1.20",
            "100.101.1.1",
            "fd00::1",
            "::ffff:10.0.0.1",
        ] {
            assert_eq!(place(ip), Some(Place::Network), "{ip}");
        }
        // 169.254.169.254 hands out credentials on cloud machines.
        for ip in [
            "8.8.8.8",
            "172.32.0.1",
            "100.128.0.1",
            "169.254.169.254",
            "0.0.0.0",
            "2606:4700::1",
            "::",
        ] {
            assert_eq!(place(ip), None, "{ip}");
        }
    }

    #[test]
    fn only_names_of_this_pc_count_as_this_pc() {
        let decide = |typed: &str, ip: &str| {
            super::decide(
                &parse(typed).unwrap(),
                &[SocketAddr::new(ip.parse().unwrap(), 80)],
            )
        };
        for (typed, ip) in [
            ("http://localhost:11434", "127.0.0.1"),
            ("http://LOCALHOST:11434", "::1"),
            ("http://127.0.0.1", "127.0.0.1"),
            ("http://[::1]", "::1"),
        ] {
            assert_eq!(decide(typed, ip), Some(Place::ThisPc), "{typed}");
        }
        // A name that leads here now can lead to another PC later.
        assert_eq!(
            decide("http://models.example", "127.0.0.1"),
            Some(Place::Network)
        );
        assert_eq!(
            decide("http://localhost.example", "127.0.0.1"),
            Some(Place::Network)
        );
        assert_eq!(decide("http://models.example", "8.8.8.8"), None);
        assert_eq!(decide("http://localhost", "192.168.1.5"), None);
    }

    #[tokio::test]
    async fn http_is_not_for_the_internet() {
        let check = |typed: &str| super::check(parse(typed).unwrap());
        assert!(check("http://8.8.8.8/v1").await.is_err());
        assert_eq!(
            check("http://127.0.0.1:1/v1").await.unwrap().place,
            Place::ThisPc
        );
        assert_eq!(
            check("https://8.8.8.8/v1").await.unwrap().place,
            Place::Secure
        );
    }
}
