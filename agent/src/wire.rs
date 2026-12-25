// Minimal macOS subset of the mitmproxy_ipc protocol, using its published field IDs.
// https://protodoc.io/mitmproxy/mitmproxy_rs/mitmproxy_ipc
use prost::Message;
use std::io::{self, ErrorKind::InvalidData};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

#[derive(Clone, PartialEq, Message)]
pub struct Filter {
    #[prost(string, repeated, tag = "1")]
    pub actions: Vec<String>,
}
impl Filter {
    pub fn only(ids: &[u32]) -> io::Result<Self> {
        if ids.is_empty() || ids.iter().any(|&id| id < 2 || id == std::process::id()) {
            return Err(io::Error::new(InvalidData, "invalid process filter"));
        }
        Ok(Self {
            actions: ids.iter().map(u32::to_string).collect(),
        })
    }
}
#[derive(Clone, PartialEq, Message)]
pub struct Address {
    #[prost(string, tag = "1")]
    pub host: String,
    #[prost(uint32, tag = "2")]
    pub port: u32,
}
impl Address {
    pub fn target(&self) -> io::Result<(&str, u16)> {
        if self.host.is_empty()
            || self.host.len() > 1024
            || self.host.contains('\0')
            || matches!(self.host.as_str(), "::" | "0.0.0.0")
            || !(1..=65535).contains(&self.port)
        {
            return Err(io::Error::new(InvalidData, "invalid target"));
        }
        Ok((&self.host, self.port as u16))
    }
}
#[derive(Clone, PartialEq, Message)]
pub struct Origin {
    #[prost(uint32, optional, tag = "1")]
    pub pid: Option<u32>,
}
#[derive(Clone, PartialEq, Message)]
pub struct Tcp {
    #[prost(message, optional, tag = "1")]
    pub remote: Option<Address>,
    #[prost(message, optional, tag = "2")]
    pub origin: Option<Origin>,
}
#[derive(Clone, PartialEq, Message)]
pub struct Udp {
    #[prost(message, optional, tag = "3")]
    pub origin: Option<Origin>,
}
#[derive(Clone, PartialEq, prost::Oneof)]
pub enum Flow {
    #[prost(message, tag = "1")]
    Tcp(Tcp),
    #[prost(message, tag = "2")]
    Udp(Udp),
}
#[derive(Clone, PartialEq, Message)]
pub struct Start {
    #[prost(oneof = "Flow", tags = "1, 2")]
    pub flow: Option<Flow>,
}
#[derive(Clone, PartialEq, Message)]
pub struct Datagram {
    #[prost(bytes = "vec", tag = "1")]
    pub data: Vec<u8>,
    #[prost(message, optional, tag = "2")]
    pub remote: Option<Address>,
}

pub async fn read<M: Message + Default>(s: &mut (impl AsyncRead + Unpin)) -> io::Result<M> {
    let size = s.read_u32().await? as usize;
    if size > 70_000 {
        return Err(io::Error::new(InvalidData, "oversized frame"));
    }
    let mut data = vec![0; size];
    s.read_exact(&mut data).await?;
    M::decode(&data[..]).map_err(|_| io::Error::new(InvalidData, "invalid frame"))
}
pub async fn write(s: &mut (impl AsyncWrite + Unpin), message: &impl Message) -> io::Result<()> {
    let data = message.encode_to_vec();
    s.write_u32(data.len() as u32).await?;
    s.write_all(&data).await
}
