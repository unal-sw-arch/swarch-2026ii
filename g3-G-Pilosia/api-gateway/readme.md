# Lab 4 — Security
**Course:** Arquitectura de Software

## Team information

|Required information|Team response|
|-|-|
|Team name|G - Pilosia|
|Full names of all team members|<ul><li>Alirio Hernando Martínez Barreto</li><li>Álvaro Andrés Romero Castro</li><li>Nicolas Pajaro Sanchez</li></ul>|
|Proyect name|Pilosia|
|Brief description of the proyect and its relevant components|An academic information system, which handles course enrollment,student schedules, and grading. It has 12 components, two are frontends one for students and teachers while the other is for administrators, those get access to the rest of the system through an api-gateway, that routes to 4 services each with its own database, the courses service that oversees enrollment, grades service that handles grades, notification service which notifies students and techers about enrollment changes, and a statistics service that records operations. Also there is a queue from events produced at the courses services to be sent to the notification and statistics services.|

## Identification of the vulnerable interaction

## Definition of scenario

|Field|Team Response|
|-|-|
|Artifact|courses and grades services. Environment No abnormal system activity.|
|Response|A rate limit is imposed such that when an address makes too may requests they get turned down.|
|Response measure|When a user reaches the rate limit they get a response with HTTP code 429 (Too many requests). Otherwise the request goest through without problem.|

**Proposed tactic**: Manage Work Requests

**Proposed architectural pattern**: Throttling

**Justification**: There is always a limit to how many users may be able to access a system, without overwhelming it. And to prevent attacks meant to crash the system, the best solution is to cut off users asking for too many things at once.

**Validation plan and evidence to collect**: Rate limit imposed in the definition of the api-gateway.

## Baseline

## Implemented Pattern

## Updated architecture

## Verification

Before the rate limiting was implemented. The system allowed all request through, no matter how many came at any given time. This can be seen with a load test using `hey` made in go. The installation and testing commands are:

```bash
# install
go install github.com/rakyll/hey@latest

# testing
hey -n 1000 -c 20 http://localhost:8000/api/students/20231002/enrollments
```

The testing comand already contains the endpoint to check the classes the fictional student <u>Andrés Martínez López</u>. It sends 1000 requests using 20 workers. This gives the result:

![Without rate limiting](without-rl.png)

As it can be seen, all the requests are accepted, and due to the volume the slowest manages to go through more than half a second later. Even if everithing is hosted in the same machine, the toll on the service can already be seen. And if it were a continous stream of request it would get overwhealmed.

After implementing the security measure, and re-running the same command as before we get the result:

![With rate limiting](with-rl.png)

Which shows that only 7 responses were actualy handled by the service with a `200 Ok`. The rest show the correct `429 Too many requests` http code, showing the user was cut off.

## Changes