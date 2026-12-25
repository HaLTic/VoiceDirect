use super::{relay, wire::*};
use prost::Message;
use std::{
    io::ErrorKind,
    time::{Duration, Instant},
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, UdpSocket, UnixStream},
    time::timeout,
};

const PID: u32 = 20234567;
fn origin() -> Option<Origin> {
    Some(Origin { pid: Some(PID) })
}
fn addr(port: u16) -> Address {
    Address {
        host: "127.0.0.1".into(),
        port: port.into(),
    }
}
fn discovery(kind: u8) -> Vec<u8> {
    let mut data = vec![0; 74];
    data[..8].copy_from_slice(&[0, kind, 0, 70, 12, 34, 56, 78]);
    data
}
fn udp() -> Start {
    Start {
        flow: Some(Flow::Udp(Udp { origin: origin() })),
    }
}

#[test]
fn never_send_an_empty_or_self_filter() {
    for id in [0, 1, std::process::id()] {
        assert!(Filter::only(&[id]).is_err());
    }
    assert!(Filter::only(&[]).is_err());
    assert_eq!(Filter::only(&[PID]).unwrap().actions, vec![PID.to_string()]);
}
#[test]
fn discovery_only_matches_a_request() {
    let mut data = discovery(1);
    assert!(relay::discovery(&data, 1));
    assert!(!relay::discovery(&discovery(2), 1));
    assert!(!relay::discovery(&data[..73], 1));
    data.push(1);
    assert!(!relay::discovery(&data, 1));
}
#[test]
fn check_protocol_tags_against_wire_bytes() {
    let bytes = [0x12u8, 4, 0x1a, 2, 8, 42];
    let parsed = Start::decode(&bytes[..]).unwrap();
    assert_eq!(
        parsed.flow,
        Some(Flow::Udp(Udp {
            origin: Some(Origin { pid: Some(42) })
        }))
    );
    let datagram = Datagram {
        data: vec![1],
        remote: Some(Address {
            host: "a".into(),
            port: 7,
        }),
    };
    assert_eq!(
        datagram.encode_to_vec(),
        [10, 1, 1, 18, 5, 10, 1, 97, 16, 7]
    );
    assert_eq!(
        Filter {
            actions: vec!["42".into()]
        }
        .encode_to_vec(),
        [10, 2, 52, 50]
    );
}
#[test]
fn reject_invalid_addresses() {
    assert!(addr(0).target().is_err());
    let mut a = addr(100);
    a.port = 70000;
    assert!(a.target().is_err());
}
#[tokio::test]
async fn bad_frame_is_bounded() {
    let (mut a, mut b) = UnixStream::pair().unwrap();
    a.write_u32(70001).await.unwrap();
    assert_eq!(
        read::<Start>(&mut b).await.unwrap_err().kind(),
        ErrorKind::InvalidData
    );
}
#[tokio::test]
async fn reject_other_clients() {
    let (a, mut b) = UnixStream::pair().unwrap();
    write(&mut b, &udp()).await.unwrap();
    assert_eq!(
        relay::forward(a, vec![PID + 1], |_| {})
            .await
            .unwrap_err()
            .kind(),
        ErrorKind::PermissionDenied
    );
}
#[tokio::test]
async fn tcp_passes_unchanged() {
    let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let remote = Some(addr(server.local_addr().unwrap().port()));
    let (a, mut b) = UnixStream::pair().unwrap();
    let check = async {
        write(
            &mut b,
            &Start {
                flow: Some(Flow::Tcp(Tcp {
                    remote,
                    origin: origin(),
                })),
            },
        )
        .await
        .unwrap();
        let (mut peer, _) = server.accept().await.unwrap();
        let mut buf = [0; 74];
        b.write_all(&discovery(1)).await.unwrap();
        peer.read_exact(&mut buf).await.unwrap();
        assert_eq!(buf.to_vec(), discovery(1));
        peer.write_all(&discovery(2)).await.unwrap();
        b.read_exact(&mut buf).await.unwrap();
        assert_eq!(buf.to_vec(), discovery(2));
    };
    timeout(Duration::from_secs(4), async {
        tokio::select! { _ = check => {}, res = relay::forward(a,vec![PID], |_|{}) => panic!("{res:?}") }
    }).await.unwrap();
}
#[tokio::test]
async fn udp_order_timing_and_reply() {
    let server = UdpSocket::bind("127.0.0.1:0").await.unwrap();
    let remote = Some(addr(server.local_addr().unwrap().port()));
    let (a, mut b) = UnixStream::pair().unwrap();
    let check = async {
        write(&mut b, &udp()).await.unwrap();
        for data in [vec![5, 4, 3], discovery(1), discovery(1)] {
            write(
                &mut b,
                &Datagram {
                    remote: remote.clone(),
                    data,
                },
            )
            .await
            .unwrap();
        }
        let mut buf = [0; 1024];
        let (n, src) = server.recv_from(&mut buf).await.unwrap();
        assert_eq!(&buf[..n], &[5, 4, 3]);
        let start = Instant::now();
        for data in [vec![0], vec![1], discovery(1), discovery(1)] {
            let (n, from) = server.recv_from(&mut buf).await.unwrap();
            assert_eq!(from, src);
            assert_eq!(buf[..n], data[..]);
            if n == 74 {
                assert!(start.elapsed() >= Duration::from_millis(40));
            }
        }
        server.send_to(&discovery(2), src).await.unwrap();
        let packet: Datagram = read(&mut b).await.unwrap();
        assert_eq!(packet.data, discovery(2));
        assert_eq!(packet.remote, remote);
    };
    timeout(Duration::from_secs(4), async {
        tokio::select! { _ = check => {}, res = relay::forward(a,vec![PID], |_|{}) => panic!("{res:?}") }
    }).await.unwrap();
}
