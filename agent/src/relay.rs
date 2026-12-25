use crate::wire::{self, Datagram, Flow, Origin, Start};
use std::{io, time::Duration};
use tokio::{
    io::copy_bidirectional,
    net::{TcpStream, UdpSocket, UnixStream},
    time::{sleep, timeout},
};

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "invalid flow")
}

pub fn discovery(data: &[u8], kind: u8) -> bool {
    data.len() == 74 && data.starts_with(&[0, kind, 0, 70])
}

fn allowed(origin: &Option<Origin>, ids: &[u32]) -> io::Result<()> {
    match origin.as_ref().and_then(|o| o.pid) {
        Some(pid) if pid > 1 && ids.contains(&pid) => Ok(()),
        _ => Err(io::Error::from(io::ErrorKind::PermissionDenied)),
    }
}

pub async fn forward(mut local: UnixStream, ids: Vec<u32>, report: fn(&str)) -> io::Result<()> {
    let start: Start = timeout(Duration::from_secs(10), wire::read(&mut local)).await??;
    match start.flow.ok_or_else(invalid)? {
        Flow::Tcp(tcp) => {
            allowed(&tcp.origin, &ids)?;
            let addr = tcp.remote.ok_or_else(invalid)?;
            let mut peer =
                timeout(Duration::from_secs(20), TcpStream::connect(addr.target()?)).await??;
            copy_bidirectional(&mut local, &mut peer).await?;
            Ok(())
        }
        Flow::Udp(udp) => {
            allowed(&udp.origin, &ids)?;
            udp_flow(local, report).await
        }
    }
}

// Read whole frames on a single future. Cancelling a partially completed read
// whenever a server datagram arrives would desynchronize the Unix stream.
async fn udp_flow(local: UnixStream, report: fn(&str)) -> io::Result<()> {
    let (mut input, mut output) = local.into_split();
    let first: Datagram = timeout(Duration::from_secs(60), wire::read(&mut input)).await??;
    let address = first.remote.clone().ok_or_else(invalid)?;
    let peer = tokio::net::lookup_host(address.target()?)
        .await?
        .next()
        .ok_or_else(invalid)?;
    let socket = UdpSocket::bind(if peer.is_ipv4() {
        "0.0.0.0:0"
    } else {
        "[::]:0"
    })
    .await?;
    socket.connect(peer).await?;
    let primed = std::cell::Cell::new(false);
    let from_client = async {
        let mut packet = first;
        loop {
            if packet.remote.as_ref().is_some_and(|r| r != &address) || packet.data.len() > 65535 {
                return Err::<(), _>(invalid());
            }
            if !primed.get() && discovery(&packet.data, 1) {
                socket.send(&[0]).await?;
                socket.send(&[1]).await?;
                primed.set(true);
                sleep(Duration::from_millis(50)).await;
                report("Discovery probes sent. Waiting for a reply.");
            }
            socket.send(&packet.data).await?;
            packet = wire::read(&mut input).await?;
        }
    };
    let from_server = async {
        let mut confirmed = false;
        let mut buf = vec![0; 65535];
        let mut packet = Datagram {
            remote: Some(address.clone()),
            data: Vec::with_capacity(1536),
        };
        loop {
            let n = socket.recv(&mut buf).await?;
            packet.data.clear();
            packet.data.extend_from_slice(&buf[..n]);
            if !confirmed && primed.get() && discovery(&packet.data, 2) {
                confirmed = true;
                report("Discovery reply received. Verify two-way audio in Discord.");
            }
            wire::write(&mut output, &packet).await?;
        }
        #[allow(unreachable_code)]
        Ok::<(), io::Error>(())
    };
    tokio::select! { r = from_client => r, r = from_server => r }
}
